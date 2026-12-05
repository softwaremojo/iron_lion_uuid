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
