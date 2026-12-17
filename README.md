# IronLion

A Ruby library, PostgreSQL trigger generator, and standalone Rust crate for
structured, time-sortable RFC 9562 UUIDv8 identifiers.

```ruby
IronLion::UUID.configure do
  tenant   bits: 20
  model    bits: 10
  node     bits: 10
  sequence bits: 12
end

id = IronLion::UUID.generate(order)

IronLion::UUID.parse(id.to_s)
# => #<IronLion::UUID::Id 01a1e923-e9f8-8010-9cc0-10d400348597
#      created_at=2026-11-17 10:53:27.416 UTC tenant=4211 model=Order node=53 sequence=0>
```

## Installation

```ruby
gem "ironlion-uuid" # Gemfile; Bundler requires it for you
require "ironlion/uuid" # anywhere else
```

## Format

An application configures one 122-bit payload layout with `IronLion::UUID.configure`.
Fields are laid out from most significant to least significant bit in
declaration order.

- If no time field is declared, a leading 48-bit `created_at` (milliseconds
  since the Unix epoch) is prepended.
- Any unused payload bits become a trailing `random` field.
- A format has exactly one time field (always first) and at most one counter.

```ruby
# config/initializers/iron_lion.rb
IronLion::UUID.configure do
  created_at bits: 44, epoch: "2026-01-01"
  tenant     bits: 20
  model      bits: 10
  node       bits: 10
  sequence   bits: 12
end
```

For `epoch:`, zone-less date/time strings (`"2026-01-01"`, `"2026-01-01 12:00"`)
and `Date` values are interpreted in UTC. Strings with an explicit offset or
recognised zone abbreviation, and `Time`/`DateTime` values, preserve their
instant. Integers are Unix milliseconds.

### Field kinds

Each declaration names a field and selects its kind and width by keyword:

| Declaration | Kind | Encoding |
|---|---|---|
| `tenant bits: 20` | `value` | non-negative integer |
| `minted_at time: 46` | `time` | milliseconds since `epoch:` (default `0`) |
| `serial counter: 12` | `counter` | per-millisecond sequence |
| `salt random: 8` | `random` | random bits |
| `subdomain chars: 6` | `text` | alphanumeric string, up to N chars |
| `cell h3: 9` | `h3` | [H3](https://h3geo.org) cell at resolution N |
| `spot geohash: 8` | `geohash` | geohash cell of N characters |

`chars:`, `h3:`, and `geohash:` compute their bit width from the precision:

- **Text (`chars:`):** bijective base 36 (`0-9`, `a-z`, case-insensitive,
  decoded lowercase), so `"abc"` and `"0abc"` remain distinct. Punctuation is
  rejected. 5 chars take 26 bits; 6 chars take 32 bits.
- **H3 (`h3:`):** stores the 7-bit base cell plus 3 bits per resolution level
  (`h3: 7` = 28 bits, `h3: 9` = 34 bits, `h3: 12` = 43 bits). Accepts an
  integer or hex cell index; finer cells are truncated to the declared parent
  resolution. Decodes to the canonical H3 hex string. To encode coordinates,
  convert them to a cell index first (for example via the `h3` gem in a
  `from:` resolver).
- **Geohash (`geohash:`):** 5 bits per character (`6` = 30 bits / ~1.2 km ×
  0.6 km; `7` = 35 bits / ~153 m; `8` = 40 bits / ~38 m × 19 m; `9` = 45 bits /
  ~4.8 m). Accepts a geohash string, `[lat, lon]`, `{lat:, lon:}`, or an object
  responding to `latitude`/`longitude`, `lat`/`lng`, or `lat`/`lon`. Decodes to
  an `IronLion::UUID::Location` (cell centre with `lat`, `lon`, `to_a`, `geohash`,
  and `latitude_error`/`longitude_error`).

### Built-in names

When declared with `bits:`, four field names carry built-in kinds:

| Name | Kind |
|---|---|
| `created_at` | `time` |
| `sequence` | `counter` |
| `random` | `random` (also absorbs leftover bits when declared last) |
| `model` | `model` (maps classes to integers via a `ModelTable`) |

## Generating ids

```ruby
IronLion::UUID.generate(order)
IronLion::UUID.generate(model: "Order", tenant: 7)
```

For each resolved field, IronLion takes the first non-`nil` value from:

1. An explicit keyword argument (`generate(tenant: 7)`).
2. The record: `#iron_lion_<field>`, `#<field>_id`, `#<field>` (for `value` and
   `text`; spatial fields omit `#<field>_id`; `geohash` also checks the
   record's own coordinates; `model` checks `#iron_lion_model`, then
   `record.class`). Objects responding to `#id` use their `#id`.
3. A `from:` callable declared on the field (`from: -> { Current.tenant_id }`
   or `from: ->(record) { ... }`).
4. `ENV["IRON_LION_<FIELD>"]`.

If no source provides a value, `IronLion::UUID::MissingValueError` is raised listing
each checked source.

An explicit time argument (e.g. `created_at:`) backdates the id; counter and
random fields cannot be supplied directly.

## Parsing and lookup

```ruby
id = IronLion::UUID.parse(params[:id]) # accepts hyphens, braces, urn:uuid:, any case
id.created_at # => 2026-11-17 10:53:27.416 UTC
id.model      # => Order
id[:tenant]   # => 4211
id.to_h
id.to_s
```

`parse` uses the configured format unless `format:` is passed explicitly:

```ruby
IronLion::UUID.parse(raw, format: IronLion::UUID.define { shard bits: 74 })
```

When the format has a `model` field, `IronLion::UUID.find(raw)` (or `id.record`)
loads the ActiveRecord row using the decoded model class.

## Models

`model` fields map class names to small integers in an append-only YAML file:

```ruby
model bits: 10, table: "config/iron_lion.yml"
```

```yaml
models:
  "User": 1
  "Order": 2
```

Numbers are assigned on first use and never reused. Pass
`IronLion::UUID::ModelTable.new(path, assign: false)` in read-only environments so
unknown models raise `IronLion::UUID::UnknownModelError`. A class may override its
number by defining `.iron_lion_model_id`.

## Rails

```bash
bin/rails generate iron_lion:install
```

This creates `config/initializers/iron_lion.rb` and `config/iron_lion.yml`.
On PostgreSQL, tables with a `uuid` primary key and no default receive IronLion ids:

```ruby
create_table :orders, id: :uuid, default: nil do |t|
  t.bigint :tenant_id
end
```

- **Install hooks:** the Railtie reinstalls PostgreSQL functions and triggers
  after migrations and schema loads (`bin/rails iron_lion:install` runs the
  same step manually and prints a per-table report).
- **Existing defaults:** tables whose `uuid` primary key has a default such as
  `gen_random_uuid()` are left untouched and noted in the install report.
- **STI:** subclasses use their `base_class` model number in both Ruby and
  PostgreSQL; `IronLion::UUID.find(id)` still instantiates the subclass.
- **Model table mode:** `config/iron_lion.yml` assigns new models in
  development and test, and is read-only in other environments.
- **`from:` resolvers:** on eligible PostgreSQL tables, when the format has a
  `from:` field, a `before_create` callback assigns missing ids in Ruby instead
  of relying on the trigger. Raw SQL and `insert_all` bypass the callback;
  the trigger remains installed and reads columns or `iron_lion.<field>` settings.

### Rails without PostgreSQL

On other databases, such as SQLite, IronLion does not install a trigger.
Don't rely on the Rails callback to assign an id. Use a primary key that can
store a UUID string (for example, `id: :string` on SQLite). Once IronLion is
configured, generate and assign the id before saving:

```ruby
order = Order.new(tenant_id: 7)
order.id = IronLion::UUID.generate(order).to_s
order.save!
```

## PostgreSQL

Outside Rails, `IronLion::UUID::PostgreSQL` generates the SQL directly:

```ruby
postgresql = IronLion::UUID::PostgreSQL.new(IronLion::UUID.format)
execute postgresql.install_sql
execute postgresql.trigger_sql("orders", model: Order)
```

When an `INSERT` leaves the id column `NULL`, the `BEFORE INSERT` trigger calls
`iron_lion_uuid(...)` and populates the column (ActiveRecord reads it back via
`RETURNING`). Supplied ids are preserved.

Field values in the trigger resolve from:

1. Row columns matching `record_methods` (e.g. `iron_lion_tenant`, `tenant_id`,
   `tenant`). If there is no direct geohash value, the trigger tries the
   coordinate pairs in order: by default `latitude`/`longitude`, `lat`/`lng`,
   then `lat`/`lon`. `h3:` accepts hex text or `bigint`.
2. Model number: an integer `iron_lion_model` column on the row, else the
   number baked into the table's trigger by `trigger_sql`.
3. PostgreSQL settings (`iron_lion.<field>`), via `ALTER DATABASE` or
   `SET LOCAL`.

If `model:` is supplied, `trigger_sql` requires a model field and checks that
the resolved ID is an integer that fits before it returns SQL. Leave `model:`
unset when there is no model field. A hash spec without `table_path` accepts
only integer IDs for `model:`.

Manual generation in SQL:

```sql
SELECT iron_lion_uuid(tenant => 7, model => 3, subdomain => 'acme');
```

`install_sql` is idempotent across format changes; `uninstall_sql` drops all
installed functions and `iron_lion_seq`. Requires PostgreSQL 13+ (for
`gen_random_uuid()`).

## Deterministic encoding

Use `Format#encode` to pack fully resolved field values into an `IronLion::UUID::Id`
without minting an ID. Supply every field, including the timestamp, counter,
and any implicit trailing `random` field. Pass a `Time` or integer Unix
milliseconds for the timestamp, integers for `bits:` and model fields, and
a geohash rather than coordinates for `geohash:` fields. Encoding does not
resolve records, read the clock or environment, draw random bits, or call
`from:` resolvers.

```ruby
format = IronLion::UUID.define { sequence counter: 12 }
id = format.encode(created_at: 1_700_000_000_000, sequence: 3, random: 0)
```

For new IDs, use `generate`, which chooses counter and random values itself.

## Format spec

`Format#to_h` returns a versioned, JSON-serialisable description of the format
consumed by `IronLion::UUID::PostgreSQL` and the Rust crate:

```json
{
  "spec_version": 1,
  "version": 8,
  "payload_bits": 122,
  "fields": [
    { "name": "created_at", "kind": "time", "bits": 48, "offset": 0, "epoch_ms": 0 },
    { "name": "tenant", "kind": "value", "bits": 20, "offset": 48,
      "record_methods": ["iron_lion_tenant", "tenant_id", "tenant"], "from": true },
    { "name": "model", "kind": "model", "bits": 10, "offset": 68,
      "table_path": "config/iron_lion.yml", "record_methods": ["iron_lion_model"] },
    { "name": "sequence", "kind": "counter", "bits": 12, "offset": 78 },
    { "name": "random", "kind": "random", "bits": 32, "offset": 90 }
  ]
}
```

- Top-level keys: `spec_version` (`1`), `version` (`8`), `payload_bits` (`122`),
  and `fields` in bit order.
- Per-field keys: `name`, `kind` (`time`, `value`, `model`, `text`, `h3`,
  `geohash`, `counter`, `random`), `bits`, `offset`.
- Required layout settings: `epoch_ms` (`time`), `chars` (`text`, `geohash`),
  and `resolution` (`h3`).
- The export also carries lookup metadata: `coordinate_methods` (`geohash`),
  `table_path` (file-backed `model`, without table contents), `record_methods`
  in lookup order for resolved fields, and `from: true` for Ruby resolvers.
  In PostgreSQL, a supplied `coordinate_methods` list replaces the default
  coordinate pairs. The trigger skips pairs with a missing or NULL column
  and uses the first complete pair. An empty list disables coordinate
  fallback; omitting the key keeps the defaults. After changing the list,
  rerun `install_sql` to update the shared trigger function.

`IronLion::UUID::PostgreSQL.new` accepts either a `Format` or this hash (with symbol or
string keys, but not both spellings of the same layout key). It validates
the v1 layout at construction and raises `IronLion::UUID::ConfigurationError` for
malformed layouts. Field widths must fill 122 bits at contiguous offsets,
with exactly one leading time field, at most one counter, and widths matching
the declared text or spatial precision.
Lookup metadata is not required for layout validation. Keep `record_methods`
on resolved fields when generating row lookup SQL with `install_sql`.

## Ordering, uniqueness, and limits

- **Wire format:** RFC 9562 UUIDv8 (122 payload bits around the 4-bit version
  and 2-bit variant). For canonical, fully resolved inputs, Ruby, PostgreSQL, and
  Rust pack the same bits (verified by shared vectors in `test_vectors/`).
- **Timestamp ordering:** ids sort by their leading time field to millisecond
  precision. Within a single millisecond, UUID order depends on bit layout: a
  varying field placed before the counter takes precedence over the counter.
- **Ruby minting:** with a counter, automatically allocated `(timestamp,
  sequence)` pairs strictly increase in allocation order on one `Format`
  instance. On clock rollback, the sequence continues at the held millisecond.
  When the counter fills, minting borrows the next logical millisecond instead
  of blocking, so encoded timestamps can lead wall time. Without a counter,
  minting holds the last successful mint's millisecond until wall time catches
  up; it does not guarantee unique IDs or strict UUID order. Explicit timestamps
  bypass both rules. Across processes, uniqueness depends on distinct
  node/application bits and random bits.
- **PostgreSQL minting:** the counter reads `nextval('iron_lion_seq') % 2^bits`
  without locking. Ids are unique across connections while fewer than `2^bits`
  are minted per millisecond; intra-millisecond order is arbitrary.
- **Backdated ids:** supplying an explicit time value uses random counter bits
  in both Ruby and PostgreSQL and leaves `iron_lion_seq` untouched.
- **Database scope:** trigger generation targets PostgreSQL only. On other
  databases, call `IronLion::UUID.generate` in Ruby.

## Rust crate

The standalone crate in `rust/` loads v1 format JSON via `Format::from_json`,
encodes and decodes UUIDv8s, and provides a thread-safe single-process
generator without Ruby or PostgreSQL. See [rust/README.md](rust/README.md).

## Development

```bash
bundle install
createdb iron_lion_test   # optional; enables :postgresql and :active_record specs
bundle exec rake          # RSpec and RuboCop
```

PostgreSQL specs use `IRON_LION_TEST_DATABASE_URL` (default
`postgres:///iron_lion_test`) and roll back each example's transaction. Set
`IRON_LION_REQUIRE_DATABASE=1` to fail instead of skipping when no database is
reachable.
