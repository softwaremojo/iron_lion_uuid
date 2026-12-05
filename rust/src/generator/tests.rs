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
