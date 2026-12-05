use std::collections::BTreeMap;

use iron_lion_uuid::{
    FieldValue::{Integer, Text},
    Format, Uuid,
};

const SPEC: &str = include_str!("../../test_vectors/spatial-canonical.json");

fn layout() -> Format {
    let vector: serde_json::Value = serde_json::from_str(SPEC).unwrap();
    Format::from_json(&vector["format"].to_string()).unwrap()
}

#[test]
fn spatial_layout_rejects_missing_out_of_range_and_inconsistent_precision() {
    for (field, invalid, precision) in [
        (1, None, "resolution"),
        (1, Some(16), "resolution"),
        (1, Some(9), "resolution"), // Width still describes resolution 8.
        (2, None, "chars"),
        (2, Some(0), "chars"),
        (2, Some(25), "chars"),
        (2, Some(7), "chars"), // Width still describes 8 characters.
    ] {
        let mut vector: serde_json::Value = serde_json::from_str(SPEC).unwrap();
        let spec = &mut vector["format"];
        let entry = spec["fields"][field].as_object_mut().unwrap();
        if let Some(invalid) = invalid {
            entry.insert(precision.into(), invalid.into());
        } else {
            entry.remove(precision);
        }
        let name = entry["name"].as_str().unwrap().to_owned();
        let error = Format::from_json(&spec.to_string()).unwrap_err();
        assert!(error.to_string().starts_with(&name), "{error}");
    }
}

fn inputs() -> BTreeMap<String, iron_lion_uuid::FieldValue> {
    BTreeMap::from([
        ("created_at".into(), Integer(1767225600000)),
        ("cell".into(), Text("8828308281fffff".into())),
        ("spot".into(), Text("u4pruydq".into())),
        ("random".into(), Integer(5)),
    ])
}

#[test]
fn spatial_fields_trim_unicode_whitespace_and_reduce_valid_finer_inputs() {
    let format = layout();
    let expected = Uuid::parse_str("019b76da-a800-8283-820a-06895bebccb5").unwrap();
    let mut fields = inputs();
    for whitespace in [" ", "\t\r\n", "\u{a0}", "\u{2003}"] {
        fields.insert(
            "cell".into(),
            Text(format!("{whitespace}0X8928308280FFFFF{whitespace}")),
        );
        fields.insert(
            "spot".into(),
            Text(format!("{whitespace}U4PRUYDQQVJXYZ{whitespace}")),
        );
        assert_eq!(format.encode(&fields).unwrap(), expected, "{whitespace:?}");
    }
    let mut fields = inputs();
    fields.insert("cell".into(), Integer(0x8928308280fffff));
    assert_eq!(format.encode(&fields).unwrap(), expected);
    assert_eq!(format.decode(expected).unwrap(), inputs());
}

#[test]
fn spatial_fields_reject_internal_whitespace_and_non_whitespace_padding() {
    let format = layout();
    for (name, value) in [
        ("cell", "8828308\t281fffff"),
        ("spot", "u4pr\u{a0}uydq"),
        ("cell", "\u{200b}8828308281fffff"),
        ("spot", "\u{200b}u4pruydq"),
        ("cell", "8828308281fffff\0"),
        ("spot", "u4pruydq\0"),
    ] {
        let mut fields = inputs();
        fields.insert(name.into(), Text(value.into()));
        let error = format.encode(&fields).unwrap_err().to_string();
        assert!(error.starts_with(&format!("{name}:")), "{value:?}: {error}");
    }
}

#[test]
fn h3_rejects_invalid_cells_and_cells_coarser_than_the_declaration() {
    let format = layout();
    let mut fields = inputs();
    for (cell, message) in [
        (Text("not hex".into()), "valid H3 cell"),
        (Text("0".into()), "valid H3 cell"),
        (Text("8928308280ffff0".into()), "valid H3 cell"), // Invalid unused digit.
        (Integer(0x8928308280ffff0), "valid H3 cell"),
        (Text("8828308281ffffe".into()), "valid H3 cell"), // Invalid unused digit.
        (Text("872830828ffffff".into()), "coarser than resolution 8"),
        (Integer(-1), "valid H3 cell"),
        (Integer(1 << 64), "valid H3 cell"),
        (Integer((1 << 63) | 0x8928308280fffff), "valid H3 cell"),
    ] {
        fields.insert("cell".into(), cell);
        let error = format.encode(&fields).unwrap_err().to_string();
        assert!(
            error.starts_with("cell:") && error.contains(message),
            "{error}"
        );
    }
}

#[test]
fn geohash_rejects_short_strings_invalid_suffixes_and_non_string_values() {
    let format = layout();
    let mut fields = inputs();
    for (spot, message) in [
        (Text("u4pru".into()), "at least 8"),
        (Text("u4pruyda".into()), "valid geohash"),
        (Text("u4pruydqa".into()), "valid geohash"),
        (Text("".into()), "valid geohash"),
        (Integer(42), "valid geohash"),
    ] {
        fields.insert("spot".into(), spot);
        let error = format.encode(&fields).unwrap_err().to_string();
        assert!(
            error.starts_with("spot:") && error.contains(message),
            "{error}"
        );
    }
}

#[test]
fn rejects_a_uuid_with_invalid_h3_payload() {
    // For this layout the all-ones payload has an H3 base cell of 127.
    let uuid = Uuid::parse_str("ffffffff-ffff-8fff-bfff-ffffffffffff").unwrap();
    let error = layout().decode(uuid).unwrap_err();
    assert!(error
        .to_string()
        .contains("cell: UUID contains an invalid H3 cell"));
}

#[test]
fn geohash_preserves_leading_zeroes_at_minimum_precision() {
    let spec = r#"{"spec_version":1,"version":8,"payload_bits":122,"fields":[
        {"name":"created_at","kind":"time","bits":117,"offset":0,"epoch_ms":0},
        {"name":"spot","kind":"geohash","bits":5,"offset":117,"chars":1}
    ]}"#;
    let format = Format::from_json(spec).unwrap();
    let fields = BTreeMap::from([
        ("created_at".into(), Integer(0)),
        ("spot".into(), Text("0".into())),
    ]);
    let uuid = Uuid::parse_str("00000000-0000-8000-8000-000000000000").unwrap();
    assert_eq!(format.encode(&fields).unwrap(), uuid);
    assert_eq!(format.decode(uuid).unwrap(), fields);
}
