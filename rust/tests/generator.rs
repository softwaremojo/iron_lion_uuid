use std::{
    collections::{BTreeMap, HashSet},
    sync::Barrier,
    thread,
};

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

#[test]
fn reports_wall_time_before_an_epoch_at_i128_max() {
    let format = Format::from_json(&format!(
        r#"{{"spec_version":1,"version":8,"payload_bits":122,"fields":[
          {{"name":"born","kind":"time","bits":1,"offset":0,"epoch_ms":{}}},
          {{"name":"tick","kind":"counter","bits":121,"offset":1}}
        ]}}"#,
        i128::MAX
    ))
    .unwrap();
    let generator = Generator::new(format).unwrap();
    let err = generator.mint(&BTreeMap::new()).unwrap_err().to_string();
    assert!(err.contains("born") && err.contains("range"), "{err}");
}

#[test]
fn a_counterless_format_still_round_trips_through_the_codec() {
    let format = Format::from_json(
        r#"{"spec_version":1,"version":8,"payload_bits":122,"fields":[
          {"name":"born","kind":"time","bits":48,"offset":0,"epoch_ms":0},
          {"name":"tenant","kind":"value","bits":74,"offset":48}
        ]}"#,
    )
    .unwrap();
    let values = BTreeMap::from([("born".into(), Integer(100)), ("tenant".into(), Integer(7))]);
    assert_eq!(
        format.decode(format.encode(&values).unwrap()).unwrap(),
        values
    );
    let err = Generator::new(format).unwrap_err();
    assert!(err.to_string().contains("requires a counter field"));
}

#[test]
fn concurrent_workers_never_repeat_a_pair_or_id() {
    const WORKERS: usize = 8;
    const MINTS_PER_WORKER: usize = 256;
    let format = format();
    let generator = Generator::new(format.clone()).unwrap();
    let start = Barrier::new(WORKERS);
    let results = thread::scope(|scope| {
        let handles: Vec<_> = (0..WORKERS)
            .map(|worker| {
                let (generator, start) = (&generator, &start);
                scope.spawn(move || {
                    let values = BTreeMap::from([("tenant".into(), Integer(worker as i128))]);
                    start.wait();
                    (0..MINTS_PER_WORKER)
                        .map(|_| generator.mint(&values).unwrap())
                        .collect::<Vec<_>>()
                })
            })
            .collect();
        handles
            .into_iter()
            .map(|handle| handle.join().unwrap())
            .collect::<Vec<_>>()
    });

    let mut ids = HashSet::new();
    let mut pairs = HashSet::new();
    for (worker, results) in results.into_iter().enumerate() {
        for id in results {
            assert!(ids.insert(id), "duplicate ID: {id}");
            let decoded = format.decode(id).unwrap();
            assert_eq!(decoded["tenant"], Integer(worker as i128));
            assert!(
                matches!(
                    (&decoded["born"], &decoded["tick"]),
                    (Integer(timestamp), Integer(counter)) if pairs.insert((*timestamp, *counter))
                ),
                "repeated or invalid pair in {id}"
            );
        }
    }
    assert_eq!(ids.len(), WORKERS * MINTS_PER_WORKER);
    assert_eq!(pairs.len(), ids.len());
}
