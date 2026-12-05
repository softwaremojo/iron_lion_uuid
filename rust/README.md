# IronLion Rust

Load a v1 JSON layout at startup, either directly authored or exported in Ruby
with `JSON.generate(format.to_h)`. No Ruby or database is needed to build or use
this crate. The explicit codec supports time, value, model, text, counter,
random, H3 and geohash fields. Ruby lookup metadata does not run in Rust.

## Explicit codec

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

Time inputs and decoded timestamps are **Unix milliseconds**, not offsets from
`epoch_ms`. Rust requires `epoch_ms` and timestamps to fit in `i128`. A layout
can still load if adding its highest offset to `epoch_ms` would exceed
`i128::MAX`: decoding such an offset or minting past the representable range
returns an error. Supply all fields explicitly, including counter and random
fields when present. The codec never reads the clock or draws randomness. The
caller chooses the layout for decoding; UUIDs do not carry a layout identifier.

### Portable inputs and Rust normalization

Bit parity with Ruby and PostgreSQL applies to the same layout and canonical,
fully resolved inputs in the shared range. Supply lowercase ASCII alphanumeric
text, valid H3 cells at the configured resolution (integer or lowercase hex
without a prefix), and lowercase geohashes at the configured precision. Do not
pad strings with whitespace. Noncanonical input acceptance, rejection, and
normalization are not shared guarantees. The rules below describe Rust.

Pass model IDs as `FieldValue::Integer`. The caller owns the number-to-model
mapping; the codec checks only the field width and does not open model tables
or run resolvers. For a `text` field, set `chars` to 1–23 and use the
corresponding bijective base-36 bit width (e.g. 6 bits for 1 character, 26 bits
for 5). Pass `FieldValue::Text` with a nonempty ASCII alphanumeric string up
to that length. Rust folds ASCII uppercase to lowercase, preserves leading
zeroes, and does not trim text fields. It rejects non-ASCII characters even
if they have an ASCII lowercase mapping (for example, `K` to `k`).

H3 fields take an integer cell index or `FieldValue::Text` containing 1–16 ASCII
hex digits (either case, optional `0x` or `0X` prefix). Rust validates
the entire cell with `h3o` before mapping a finer cell to the configured
parent; it rejects coarser cells. For example, Rust rejects `8928308280ffff0`
at resolution 8 because of the malformed unused digit, even though Ruby and
PostgreSQL can discard that digit when packing the parent. Decode validates
the reconstructed cell and returns its canonical lowercase hex index.

Geohash fields take a string in either ASCII case, require at least the
configured number of characters, and validate every digit, even in a suffix
that will be discarded. Decode returns the lowercase prefix at the configured
precision, preserving leading zeroes. Convert coordinates to an H3 cell or
geohash before calling the explicit codec.

For H3 and geohash strings, Rust's `str::trim` removes leading and trailing
Unicode `White_Space` characters, including ASCII tabs and newlines and
U+00A0 NO-BREAK SPACE. It does not remove internal whitespace, NUL, or
U+200B ZERO WIDTH SPACE; those make the input invalid. This is not the same
as Ruby's `strip` or PostgreSQL's default `btrim`.

## Automatic minting

Construct one `Generator` at startup and share it by reference or with
`Arc<Generator>`. Call `mint(&values)` once per ID. Supply only application
fields; the generator supplies time, counter and any random fields. Use the
explicit codec instead if you need to set those fields yourself. Counterless
formats remain usable with the explicit codec but cannot construct a generator.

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

Successful mints from one generator are unique and have strictly increasing
`(timestamp, counter)` pairs in minting order. Threads can return in a different
order. UUIDs sort by timestamp, but within a millisecond a varying field before
the counter can make UUID order differ from mint order.

When the counter fills, the generator borrows the next millisecond rather than
waiting for the clock. Logical time never goes backward on clock rollback, and
minting returns an error rather than wrapping when the format's time range is
exhausted. Decoded timestamps can lead wall time; do not use them as authoritative
event times. There is no uniqueness guarantee across generators, processes, or
restarts.

## Bevy benchmark

The [headless spawn-burst benchmark](benchmarks/bevy-spawn/README.md) measures
single-ID minting with one shared generator. It has its own Cargo manifest and
lockfile, so building the core crate does not pull in Bevy.

## Verification

From the repository root, with a local PostgreSQL server running. The vector
checks use a session-owned database and drop it on exit:

```sh
cargo fmt --manifest-path rust/Cargo.toml --check
cargo test --locked --manifest-path rust/Cargo.toml

(
  db="iron_lion_test_rust_$$"
  createdb "$db" || exit 1
  trap 'dropdb "$db"' EXIT
  IRON_LION_TEST_DATABASE_URL="postgres:///$db" IRON_LION_REQUIRE_DATABASE=1 \
    bundle exec rspec spec/iron_lion/compatibility_vectors_spec.rb spec/iron_lion/postgres_vectors_spec.rb
)
```

The two Ruby specs run as part of `bundle exec rake`. CI requires a working
PostgreSQL connection and runs the Rust suite as a separate job.
