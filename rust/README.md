# IronLion Rust

Standalone Rust codec and single-process generator for IronLion UUIDv8s. It
loads the v1 format JSON (authored directly or exported from Ruby with
`JSON.generate(format.to_h)`) with no Ruby or PostgreSQL dependency.

## Minting IDs

Create one `Generator` at startup, share it via `Arc<Generator>`, and pass only
your application fields to `mint`. The generator fills time, counter, and
random fields automatically.

```rust
use std::{collections::BTreeMap, sync::Arc};
use iron_lion_uuid::{FieldValue::Integer, Format, Generator};

let format = Format::from_json(r#"{
  "spec_version": 1, "version": 8, "payload_bits": 122,
  "fields": [
    {"name":"created_at","kind":"time","bits":48,"offset":0,"epoch_ms":0},
    {"name":"tenant","kind":"value","bits":62,"offset":48},
    {"name":"sequence","kind":"counter","bits":12,"offset":110}
  ]
}"#)?;

let generator = Arc::new(Generator::new(format.clone())?);
let id = generator.mint(&BTreeMap::from([("tenant".into(), Integer(7))]))?;

assert_eq!(format.decode(id)?["tenant"], Integer(7));
# Ok::<(), iron_lion_uuid::Error>(())
```

Automatic minting requires a `counter` field in the layout; counterless layouts
use the explicit codec below.

## Explicit encoding and decoding

Use `Format::encode` and `Format::decode` when you want to supply every field
yourself (including time, counter, and random) or decode IDs minted by Ruby or
PostgreSQL. The codec never reads the clock or draws randomness.

```rust
use std::collections::BTreeMap;
use iron_lion_uuid::{FieldValue::Integer, Format};

let format = Format::from_json(r#"{
  "spec_version": 1, "version": 8, "payload_bits": 122,
  "fields": [
    {"name":"created_at","kind":"time","bits":48,"offset":0,"epoch_ms":0},
    {"name":"tenant","kind":"value","bits":20,"offset":48},
    {"name":"random","kind":"random","bits":54,"offset":68}
  ]
}"#)?;

let fields = BTreeMap::from([
    ("created_at".into(), Integer(1_767_225_600_000)),
    ("tenant".into(), Integer(7)),
    ("random".into(), Integer(42)),
]);

let uuid = format.encode(&fields)?;
assert_eq!(format.decode(uuid)?, fields);
# Ok::<(), iron_lion_uuid::Error>(())
```

## Field values

| Kind | Input (`FieldValue`) | Decoded (`FieldValue`) |
|---|---|---|
| `time` | `Integer` (Unix milliseconds) | `Integer` (Unix milliseconds) |
| `value`, `model`, `counter`, `random` | `Integer` | `Integer` |
| `text` | `Text` (1–23 ASCII alphanumeric chars) | `Text` (lowercase) |
| `h3` | `Integer` or `Text` (hex cell index) | `Text` (canonical lowercase hex) |
| `geohash` | `Text` (geohash string) | `Text` (lowercase prefix) |

Model IDs are caller-supplied integers; Ruby lookup metadata (`record_methods`,
`from`, `table_path`) is ignored in Rust. Convert coordinates to H3 or geohash
before encoding.

## Ordering, uniqueness, and limits

- **Single-generator uniqueness:** successful mints from one `Generator` are
  unique and have strictly increasing `(timestamp, counter)` pairs in mint
  order. There is no uniqueness guarantee across separate generators,
  processes, or restarts.
- **UUID order vs mint order:** UUIDs sort by timestamp, but a varying field
  before the counter can make intra-millisecond UUID order differ from mint
  order.
- **Logical time:** when the counter fills or the wall clock steps back, the
  generator borrows the next logical millisecond instead of blocking, and
  returns an error rather than wrapping if the format's time range is
  exhausted. Decoded timestamps can lead wall time.

## Deep dive and benchmarks

- **[Rust internals, normalization, and verification](../docs/rust.md)** —
  exact `i128` range rules, text/H3/geohash validation and whitespace
  differences vs Ruby/PostgreSQL, and cross-backend test-vector commands.
- **[Bevy spawn-burst benchmark](benchmarks/bevy-spawn/README.md)** —
  standalone headless benchmark (separate Cargo manifest, so the core crate
  does not depend on Bevy).
