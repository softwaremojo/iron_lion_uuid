# Shared IronLion compatibility vectors

Each JSON file describes one deterministic case:

- `format`: a complete v1 layout (same shape as Ruby `Format#to_h`).
- `inputs`: a field-name map of canonical, fully resolved values, including
  the timestamp as integer Unix milliseconds and explicit counter/random values
  when present.
- `uuid`: expected UUIDv8, in canonical hyphenated form.
- `decoded`: expected decoded values by field name, with time normalized to
  integer Unix milliseconds, H3 to canonical hex, and geohash to its
  canonical string (not Ruby's `Location` object).

These vectors assert bit parity, not which noncanonical inputs each back end
accepts or how it normalizes them. Use lowercase ASCII alphanumeric text,
valid H3 cells at the configured resolution (integers or lowercase hex strings
without a prefix), and lowercase geohashes at the configured precision. Do
not pad strings with whitespace. Keep normalization and rejection cases in
back-end-specific tests.

Text values are JSON strings. Model IDs remain integers. Integers are exact
JSON number tokens, including values above 64 bits. Do not round-trip these
fixtures through a floating-point JSON parser. Add new cases as separate files;
all three runners discover them automatically. Rust and
Ruby assert encoding and decoding; PostgreSQL asserts only encoding, through
its deterministic field helpers and UUID packer. Public minting is tested
separately, since its clock, counter and entropy policies are not bit parity.
