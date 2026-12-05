use std::collections::BTreeMap;

use iron_lion_uuid::{FieldValue::Integer, Format, Generator};

fn format() -> Format {
    Format::from_json(
        r#"{
          "spec_version": 1, "version": 8, "payload_bits": 122,
          "fields": [
            {"name":"born","kind":"time","bits":48,"offset":0,"epoch_ms":0},
            {"name":"tenant","kind":"value","bits":72,"offset":48},
            {"name":"tick","kind":"counter","bits":2,"offset":120}
          ]
        }"#,
    )
    .unwrap()
}

#[test]
fn mints_with_named_application_fields() {
    let format = format();
    let generator = Generator::new(format.clone()).unwrap();
    let id = generator
        .mint(&BTreeMap::from([("tenant".into(), Integer(7))]))
        .unwrap();
    let decoded = format.decode(id).unwrap();
    assert!(matches!(decoded["born"], Integer(ms) if ms > 0));
    assert_eq!(decoded["tenant"], Integer(7));
    assert_eq!(decoded["tick"], Integer(0));
}

#[test]
fn fills_a_random_field_without_caller_input() {
    let format = Format::from_json(
        r#"{"spec_version":1,"version":8,"payload_bits":122,"fields":[
          {"name":"born","kind":"time","bits":48,"offset":0,"epoch_ms":0},
          {"name":"tick","kind":"counter","bits":2,"offset":48},
          {"name":"salt","kind":"random","bits":72,"offset":50}
        ]}"#,
    )
    .unwrap();
    let generator = Generator::new(format.clone()).unwrap();
    let draw = || {
        let id = generator.mint(&BTreeMap::new()).unwrap();
        let salt = format.decode(id).unwrap().remove("salt").unwrap();
        assert!(matches!(salt, Integer(n) if (0..(1_i128 << 72)).contains(&n)));
        salt
    };
    let first = draw();
    // Not a distribution/uniqueness promise: catch a constant or truncated draw.
    let rest: Vec<_> = (0..16).map(|_| draw()).collect();
    assert!(rest.iter().any(|salt| *salt != first));
    assert!(rest
        .iter()
        .any(|salt| matches!(salt, Integer(n) if *n >= 1_i128 << 64)));
}

#[test]
fn rejects_caller_overrides_of_generated_fields() {
    let generator = Generator::new(format()).unwrap();
    for generated_field in ["born", "tick"] {
        let fields = BTreeMap::from([
            ("tenant".into(), Integer(7)),
            (generated_field.into(), Integer(1)),
        ]);
        let err = generator.mint(&fields).unwrap_err();
        assert!(err.to_string().contains(generated_field));
        assert!(err.to_string().contains("generated"));
    }
}
