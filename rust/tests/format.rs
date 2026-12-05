use iron_lion_uuid::Format;
use serde_json::{json, Value};

fn layout() -> Value {
    json!({"spec_version": 1, "version": 8, "payload_bits": 122, "fields": [
        {"name": "created_at", "kind": "time", "bits": 48, "offset": 0, "epoch_ms": 0},
        {"name": "tenant", "kind": "value", "bits": 20, "offset": 48,
         "record_methods": ["iron_lion_tenant", "tenant_id", "tenant"], "from": true},
        {"name": "sequence", "kind": "counter", "bits": 12, "offset": 68},
        {"name": "random", "kind": "random", "bits": 42, "offset": 80}
    ]})
}

#[test]
fn loads_valid_v1_layout_with_ruby_lookup_metadata() {
    let mut json = layout();
    json["fields"][1]["table_path"] = json!("db/model_ids.yml");
    json["fields"][1]["future_extension"] = json!({"chars": 3});
    json["future_extension"] = json!(true);
    assert!(Format::from_json(&json.to_string()).is_ok());
}

#[test]
fn explains_field_name_syntax_for_invalid_names() {
    let mut json = layout();
    json["fields"][1]["name"] = json!("_tenant2");
    assert!(Format::from_json(&json.to_string()).is_ok());
    for name in ["", "1tenant", "Tenant", "ténant", "tenant-id"] {
        json["fields"][1]["name"] = json!(name);
        let error = Format::from_json(&json.to_string())
            .unwrap_err()
            .to_string();
        assert!(error.contains(&format!("{name:?}")), "{error}");
        assert!(
            error.contains("start with a lowercase ASCII letter or '_'"),
            "{error}"
        );
        assert!(
            error.contains("continue with lowercase ASCII letters, digits or '_'"),
            "{error}"
        );
    }
}

#[test]
fn rejects_kind_specific_keys_on_the_wrong_kind() {
    for (index, field, kind, key, value) in [
        (1, "tenant", "value", "chars", json!(1)),
        (0, "created_at", "time", "resolution", json!(null)),
        (2, "sequence", "counter", "epoch_ms", json!(0)),
        (3, "random", "random", "chars", json!({})),
    ] {
        let mut json = layout();
        json["fields"][index][key] = value;
        let error = Format::from_json(&json.to_string())
            .unwrap_err()
            .to_string();
        assert!(
            error.contains(field) && error.contains(kind) && error.contains(key),
            "{error}"
        );
    }
}

#[test]
fn rejects_unsupported_header() {
    for (key, value) in [("spec_version", 2), ("version", 7), ("payload_bits", 121)] {
        let mut json = layout();
        json[key] = value.into();
        let error = Format::from_json(&json.to_string()).err().unwrap();
        assert!(error.to_string().contains(key), "{error}");
    }
}

#[test]
fn rejects_malformed_layouts_before_use() {
    for (index, key, value, reason) in [
        (0, "kind", json!("value"), "leading time"),
        (0, "epoch_ms", Value::Null, "epoch_ms"),
        (1, "kind", json!("time"), "leading time"),
        (1, "name", json!("created_at"), "duplicate"),
        (1, "name", json!(""), "name"),
        (1, "name", json!("123"), "name"),
        (1, "bits", json!(0), "width"),
        (1, "bits", json!(123), "width"),
        (1, "offset", json!(47), "offset"),
        (1, "offset", json!(49), "offset"),
        (2, "kind", json!("unknown"), "unsupported field kind"),
        (3, "kind", json!("counter"), "one counter"),
        (3, "bits", json!(41), "122"),
        (3, "bits", json!(43), "122"),
    ] {
        let mut json = layout();
        json["fields"][index][key] = value;
        let error = Format::from_json(&json.to_string()).err().unwrap();
        assert!(error.to_string().contains(reason), "{json}: {error}");
    }
    let mut json = layout();
    json["fields"] = json!([]);
    assert!(Format::from_json(&json.to_string()).is_err());
    assert!(Format::from_json("not JSON").is_err());
}

#[test]
fn rejects_an_epoch_that_is_itself_outside_i128() {
    let json = layout().to_string();
    for epoch in [
        "170141183460469231731687303715884105728",
        "-170141183460469231731687303715884105729",
    ] {
        let json = json.replace("\"epoch_ms\":0", &format!("\"epoch_ms\":{epoch}"));
        let error = Format::from_json(&json).unwrap_err().to_string();
        assert!(
            error.contains("created_at") && error.contains("epoch_ms"),
            "{error}"
        );
    }
}

#[test]
fn rejects_positional_arrays_in_place_of_spec_objects() {
    let mut json = layout();
    let positional = json!(["created_at", "time", 48, 0, 0]);
    json["fields"][0] = positional;
    assert!(Format::from_json(&json.to_string()).is_err());
    let array = json!([1, 8, 122, layout()["fields"]]);
    assert!(Format::from_json(&array.to_string()).is_err());
}
