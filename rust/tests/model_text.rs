use std::collections::BTreeMap;

use iron_lion_uuid::{FieldValue::Integer, Format, Uuid};
use serde_json::Value;

fn vector_format(vector: &str) -> Value {
    serde_json::from_str::<Value>(vector).unwrap()["format"].take()
}

#[test]
fn numeric_model_ids_respect_the_declared_width() {
    let layout = vector_format(include_str!("../../test_vectors/model-numeric-max.json"));
    let format = Format::from_json(&layout.to_string()).unwrap();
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

fn text_layout() -> Value {
    vector_format(include_str!("../../test_vectors/text-one-char.json"))
}

#[test]
fn text_folds_ascii_case_but_rejects_the_unicode_kelvin_sign() {
    use iron_lion_uuid::FieldValue::Text;

    let format = Format::from_json(&text_layout().to_string()).unwrap();
    let mut fields = BTreeMap::from([
        ("created_at".into(), Integer(1_767_225_600_001)),
        ("code".into(), Text("K".into())),
        ("flags".into(), Integer(1)),
    ]);
    let uuid = Uuid::parse_str("019b76da-a801-8540-8000-000000000001").unwrap();
    assert_eq!(format.encode(&fields).unwrap(), uuid);
    fields.insert("code".into(), Text("k".into()));
    assert_eq!(format.decode(uuid).unwrap(), fields);

    fields.insert("code".into(), Text("\u{212a}".into()));
    let error = format.encode(&fields).unwrap_err().to_string();
    assert!(
        error.starts_with("code:") && error.contains("ASCII"),
        "{error}"
    );
}

#[test]
fn text_declarations_require_precision_and_its_exact_width() {
    for chars in [Value::Null, 0.into(), 24.into()] {
        let mut layout = text_layout();
        layout["fields"][1]["chars"] = chars;
        let error = Format::from_json(&layout.to_string())
            .unwrap_err()
            .to_string();
        assert!(error.contains("chars"), "{error}");
    }

    let mut malformed = text_layout();
    malformed["fields"][1]["chars"] = "1".into();
    assert!(Format::from_json(&malformed.to_string()).is_err());

    let mut layout = text_layout();
    layout["fields"][1]["bits"] = 7.into();
    layout["fields"][2]["bits"] = 67.into();
    layout["fields"][2]["offset"] = 55.into();
    let error = Format::from_json(&layout.to_string())
        .unwrap_err()
        .to_string();
    assert!(error.contains("code") && error.contains("width"), "{error}");
}

#[test]
fn text_encoding_rejects_invalid_values() {
    use iron_lion_uuid::FieldValue::Text;

    let format = Format::from_json(&text_layout().to_string()).unwrap();
    let mut fields = BTreeMap::from([
        ("created_at".into(), Integer(1)),
        ("flags".into(), Integer(42)),
    ]);
    for (value, reason) in [
        (Text("".into()), "blank"),
        (Text("A0".into()), "longer than 1"),
        (Text("-".into()), "letters and digits"),
        (Text(" ".into()), "letters and digits"),
        (Text("é".into()), "letters and digits"),
        (Integer(5), "expected text"),
    ] {
        fields.insert("code".into(), value);
        let error = format.encode(&fields).unwrap_err().to_string();
        assert!(error.contains("code") && error.contains(reason), "{error}");
    }
    fields.insert("code".into(), Text("a".into()));
    fields.insert("flags".into(), Text("42".into()));
    let error = format.encode(&fields).unwrap_err().to_string();
    assert!(
        error.contains("flags") && error.contains("expected integer"),
        "{error}"
    );
}
