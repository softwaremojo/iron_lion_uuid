use std::collections::BTreeMap;

use iron_lion_uuid::{FieldValue::Integer, Format};

#[test]
fn numeric_model_ids_respect_the_declared_width() {
    let vector: serde_json::Value =
        serde_json::from_str(include_str!("../../test_vectors/model-numeric-max.json")).unwrap();
    let format = Format::from_json(&vector["format"].to_string()).unwrap();
    let mut values = BTreeMap::from([
        ("created_at".into(), Integer(1_767_225_600_000)),
        ("model".into(), Integer(0)),
        ("tenant".into(), Integer(18)),
    ]);
    let zero = format.encode(&values).unwrap();
    assert_eq!(format.decode(zero).unwrap(), values);
    for invalid in [-1, 4096] {
        values.insert("model".into(), Integer(invalid));
        let error = format.encode(&values).unwrap_err().to_string();
        assert!(
            error.contains("model") && error.contains("12-bit"),
            "{error}"
        );
    }
}
