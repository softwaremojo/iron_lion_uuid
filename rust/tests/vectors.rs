use std::{collections::BTreeMap, fs, path::Path};

use iron_lion_uuid::{FieldValue, Format, Uuid};
use serde::Deserialize;
use serde_json::value::RawValue;

#[derive(Deserialize)]
struct Vector<'a> {
    #[serde(borrow)]
    format: &'a RawValue,
    #[serde(borrow)]
    inputs: BTreeMap<String, &'a RawValue>,
    uuid: String,
    #[serde(borrow)]
    decoded: BTreeMap<String, &'a RawValue>,
}

fn values(values: BTreeMap<String, &RawValue>) -> BTreeMap<String, FieldValue> {
    values
        .into_iter()
        .map(|(name, raw)| {
            let value = if raw.get().starts_with('"') {
                FieldValue::Text(serde_json::from_str(raw.get()).unwrap())
            } else {
                FieldValue::Integer(serde_json::from_str(raw.get()).unwrap())
            };
            (name, value)
        })
        .collect()
}

#[test]
fn shared_vectors_match_uuid_bytes_and_decoded_values() {
    let dir = Path::new(env!("CARGO_MANIFEST_DIR")).join("../test_vectors");
    let mut count = 0;
    for entry in fs::read_dir(dir).unwrap() {
        let path = entry.unwrap().path();
        if path.extension().and_then(|ext| ext.to_str()) != Some("json") {
            continue;
        }
        count += 1;
        let json = fs::read_to_string(&path).unwrap();
        let vector: Vector<'_> = serde_json::from_str(&json).unwrap();
        let format = Format::from_json(vector.format.get()).unwrap();
        let expected = Uuid::parse_str(&vector.uuid).unwrap();
        let inputs = values(vector.inputs);
        let decoded = values(vector.decoded);
        assert_eq!(
            format.encode(&inputs).unwrap().as_bytes(),
            expected.as_bytes(),
            "{path:?}"
        );
        assert_eq!(format.decode(expected).unwrap(), decoded, "{path:?}");
    }
    assert!(count > 0, "no shared vectors read");
}
