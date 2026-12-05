use super::*;
use crate::FieldValue::Integer;

fn layout(time_bits: u8, epoch_ms: i128) -> Format {
    let value_bits = 120 - time_bits;
    Format::from_json(&format!(
        r#"{{"spec_version":1,"version":8,"payload_bits":122,"fields":[
          {{"name":"born","kind":"time","bits":{time_bits},"offset":0,"epoch_ms":{epoch_ms}}},
          {{"name":"tenant","kind":"value","bits":{value_bits},"offset":{time_bits}}},
          {{"name":"tick","kind":"counter","bits":2,"offset":120}}
        ]}}"#
    ))
    .unwrap()
}

fn mint_at(generator: &Generator, wall_ms: i128, tenant: i128) -> Uuid {
    generator
        .mint_at(
            &BTreeMap::from([("tenant".into(), Integer(tenant))]),
            wall_ms,
        )
        .unwrap()
}

fn pair(format: &Format, uuid: Uuid) -> (FieldValue, FieldValue) {
    let decoded = format.decode(uuid).unwrap();
    (decoded["born"].clone(), decoded["tick"].clone())
}

#[test]
fn borrows_logical_milliseconds_during_a_burst() {
    let format = layout(48, 100);
    let generator = Generator::new(format.clone()).unwrap();
    for (timestamp, counter) in [(102, 0), (102, 1), (102, 2), (102, 3), (103, 0), (103, 1)] {
        let id = mint_at(&generator, 102, 7);
        assert_eq!(pair(&format, id), (Integer(timestamp), Integer(counter)));
    }
}

#[test]
fn increasing_wall_time_starts_a_new_sequence_and_rollback_stays_at_that_time() {
    let format = layout(48, 100);
    let generator = Generator::new(format.clone()).unwrap();
    for (wall_ms, timestamp, counter) in [(103, 103, 0), (103, 103, 1), (110, 110, 0), (99, 110, 1)]
    {
        let id = mint_at(&generator, wall_ms, 7);
        assert_eq!(pair(&format, id), (Integer(timestamp), Integer(counter)));
    }
}

#[test]
fn a_varying_field_before_the_counter_can_reverse_uuid_order() {
    let format = layout(48, 100);
    let generator = Generator::new(format.clone()).unwrap();
    let first = mint_at(&generator, 102, 7);
    let second = mint_at(&generator, 102, 6);
    assert_eq!(pair(&format, first), (Integer(102), Integer(0)));
    assert_eq!(pair(&format, second), (Integer(102), Integer(1)));
    assert!(first > second);
}

#[test]
fn rejects_range_exhaustion_without_wrapping() {
    for (epoch, last_ms) in [
        (100, 101),
        (i128::MAX - 1, i128::MAX),
        (i128::MAX, i128::MAX),
    ] {
        let format = layout(1, epoch);
        let generator = Generator::new(format.clone()).unwrap();
        for counter in 0..4 {
            let id = mint_at(&generator, last_ms, 7);
            assert_eq!(pair(&format, id), (Integer(last_ms), Integer(counter)));
        }
        let values = BTreeMap::from([("tenant".into(), Integer(7))]);
        for wall_ms in [last_ms, epoch] {
            let err = generator.mint_at(&values, wall_ms).unwrap_err();
            assert!(err.to_string().contains("logical timestamp"), "{err}");
            assert!(err.to_string().contains("born"), "{err}");
        }
    }
}

#[test]
fn errors_do_not_advance_the_sequence() {
    let format = layout(1, -100);
    let generator = Generator::new(format.clone()).unwrap();
    let values = BTreeMap::from([("tenant".into(), Integer(7))]);
    assert!(generator.mint_at(&values, -101).is_err());
    assert!(generator.mint_at(&values, -98).is_err());
    assert_eq!(
        pair(&format, mint_at(&generator, -100, 7)),
        (Integer(-100), Integer(0))
    );
    assert!(generator.mint_at(&BTreeMap::new(), -99).is_err());
    assert_eq!(
        pair(&format, mint_at(&generator, -100, 7)),
        (Integer(-100), Integer(1))
    );
}
