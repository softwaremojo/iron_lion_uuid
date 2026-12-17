# Rust crate: internals and edge cases

Read this for the exact input validation, normalization, `i128` range rules,
and cross-backend verification details behind `rust/`. For everyday usage, see
[rust/README.md](../rust/README.md).

## Timestamps and `i128` range

Time inputs and decoded timestamps are **Unix milliseconds**, not offsets from
`epoch_ms`. Rust requires `epoch_ms` and timestamps to fit in `i128`.

A layout can still load if adding its highest offset to `epoch_ms` would exceed
`i128::MAX`: decoding such an offset or minting past the representable range
returns an error rather than wrapping.

## Portable inputs and Rust normalization

Bit parity with Ruby and PostgreSQL applies to the same layout and canonical,
fully resolved inputs in the shared range:

- lowercase ASCII alphanumeric text
- valid H3 cells at the configured resolution (integer or lowercase hex without
  a prefix)
- lowercase geohashes at the configured precision
- no leading or trailing whitespace padding

Noncanonical input acceptance, rejection, and normalization are not shared
guarantees. The rules below describe Rust specifically:

- **Model IDs:** pass as `FieldValue::Integer`. The caller owns the
  number-to-model mapping; the codec checks only the field width and does not
  open model tables or run Ruby resolvers.
- **Text (`chars` 1–23):** use the corresponding bijective base-36 bit width
  (e.g. 6 bits for 1 character, 26 bits for 5). Pass `FieldValue::Text` with a
  nonempty ASCII alphanumeric string up to that length. Rust folds ASCII
  uppercase to lowercase, preserves leading zeroes, and does not trim text
  fields. It rejects non-ASCII characters even if they have an ASCII lowercase
  mapping (for example, `K` to `k`).
- **H3:** accepts an integer cell index or `FieldValue::Text` containing 1–16
  ASCII hex digits (either case, optional `0x` or `0X` prefix). Rust validates
  the entire cell with `h3o` before mapping a finer cell to the configured
  parent; it rejects coarser cells. For example, Rust rejects `8928308280ffff0`
  at resolution 8 because of the malformed unused digit, even though Ruby and
  PostgreSQL can discard that digit when packing the parent. Decode validates
  the reconstructed cell and returns its canonical lowercase hex index.
- **Geohash:** accepts a string in either ASCII case, requires at least the
  configured number of characters, and validates every digit — even in a suffix
  that will be discarded. Decode returns the lowercase prefix at the configured
  precision, preserving leading zeroes. Convert coordinates to an H3 cell or
  geohash before calling the explicit codec.
- **Whitespace trimming (H3 and geohash only):** Rust's `str::trim` removes
  leading and trailing Unicode `White_Space` characters, including ASCII tabs,
  newlines, and U+00A0 NO-BREAK SPACE. It does not remove internal whitespace,
  NUL, or U+200B ZERO WIDTH SPACE; those make the input invalid. This differs
  from Ruby's `strip` and PostgreSQL's default `btrim`.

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
    bundle exec rspec spec/ironlion/uuid/compatibility_vectors_spec.rb \
      spec/ironlion/uuid/postgresql_vectors_spec.rb
)
```

The two Ruby specs also run as part of `bundle exec rake`. CI runs the Rust
suite as a separate job alongside the Ruby/PostgreSQL matrix.
