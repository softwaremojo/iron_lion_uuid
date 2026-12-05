# Shared IronLion compatibility vectors

Each JSON file describes one deterministic case:

- `format`: a complete v1 layout (same shape as Ruby `Format#to_h`).
- `inputs`: a field-name map of fully resolved values, including the timestamp
  as integer Unix milliseconds and explicit counter/random values when present.
- `uuid`: expected UUIDv8, in canonical hyphenated form.
- `decoded`: expected decoded values by field name, with time normalized to
  integer Unix milliseconds, H3 to canonical hex, and geohash to its
  canonical string (not Ruby's `Location` object).

Text values are JSON strings. Model IDs remain integers. Integers are exact
JSON number tokens, including values above 64 bits. Do not round-trip these
fixtures through a floating-point JSON parser. Add new cases as separate files;
all three runners discover them automatically. Rust and
Ruby assert encoding and decoding; PostgreSQL asserts only encoding, through
its deterministic field helpers and UUID packer. Public minting is tested
separately, since its clock, counter and entropy policies are not bit parity.
