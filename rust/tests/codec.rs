use std::collections::BTreeMap;

use iron_lion_uuid::{FieldValue::Integer, Format, Uuid};

fn format() -> Format {
    Format::from_json(
        r#"{"spec_version":1,"version":8,"payload_bits":122,"fields":[
        {"name":"stamp","kind":"time","bits":4,"offset":0,"epoch_ms":-20},
        {"name":"tenant","kind":"value","bits":3,"offset":4},
        {"name":"serial","kind":"counter","bits":2,"offset":7},
        {"name":"salt","kind":"random","bits":113,"offset":9}] }"#,
    )
    .unwrap()
}

fn inputs() -> BTreeMap<String, iron_lion_uuid::FieldValue> {
    BTreeMap::from([
        ("stamp".into(), Integer(-10)),
        ("tenant".into(), Integer(7)),
        ("serial".into(), Integer(3)),
        ("salt".into(), Integer((1 << 113) - 1)),
    ])
}

#[test]
fn rejects_out_of_range_inputs_for_each_kind() {
    let format = format();
    for (name, value) in [
        ("stamp", -21),
        ("stamp", -4),
        ("stamp", i128::MAX),
        ("tenant", -1),
        ("tenant", 8),
        ("serial", -1),
        ("serial", 4),
        ("salt", -1),
        ("salt", 1 << 113),
    ] {
        let mut values = inputs();
        values.insert(name.into(), Integer(value));
        let error = format.encode(&values).unwrap_err().to_string();
        assert!(error.contains(name) && error.contains("range"), "{error}");
    }
}

#[test]
fn requires_exactly_the_formats_fields() {
    let format = format();
    let mut values = inputs();
    values.remove("serial");
    assert!(format
        .encode(&values)
        .unwrap_err()
        .to_string()
        .contains("missing field serial"));
    let mut values = inputs();
    values.insert("unexpected".into(), Integer(0));
    assert!(format
        .encode(&values)
        .unwrap_err()
        .to_string()
        .contains("unknown field unexpected"));
}

#[test]
fn rejects_non_v8_version_and_non_rfc_variant() {
    let format = format();
    let valid = format.encode(&inputs()).unwrap();
    let mut bytes = *valid.as_bytes();
    bytes[6] ^= 0x10;
    assert!(format.decode(Uuid::from_bytes(bytes)).is_err());
    for variant in [0x00, 0x40, 0xc0] {
        let mut bytes = *valid.as_bytes();
        bytes[8] = (bytes[8] & 0x3f) | variant;
        assert!(format.decode(Uuid::from_bytes(bytes)).is_err());
    }
}
