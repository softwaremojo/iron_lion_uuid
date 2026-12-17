# PostgreSQL back end: internals

Read this before changing `lib/ironlion/uuid/postgresql.rb`,
`lib/ironlion/uuid/postgresql/helpers.sql` or the `:postgresql` specs. The README's
PostgreSQL and ordering sections describe the public behaviour; this file
covers how it is built and what is settled.

## Pieces

- `lib/ironlion/uuid/postgresql/helpers.sql` holds static helper functions that
  don't depend on the format.
- `IronLion::UUID::PostgreSQL` (`lib/ironlion/uuid/postgresql.rb`) generates the rest
  from the format: the `iron_lion_uuid(...)` function and the generic
  `iron_lion_assign_id()` trigger function.
- One trigger function serves every table. Each table's trigger passes the model number
  and the id column as trigger arguments.

## Value resolution in SQL

- The trigger reads the inserted row as jsonb, using the same column conventions as the
  Ruby `Resolver`. An integer `iron_lion_model` column overrides the trigger's model number.
- `iron_lion.<field>` settings take the place of `ENV["IRON_LION_<FIELD>"]`.
- STI subclasses are numbered by their `base_class` in both back ends,
  including when generating a trigger from a hash with `table_path`.
  `trigger_sql` validates the resolved numeric ID against the model field
  before emitting SQL. An integer on the inserted row is still checked by
  the database and can override the trigger ID.
- A direct geohash value wins over coordinate lookup. Otherwise the trigger
  uses the first complete pair in `coordinate_methods`, defaulting to
  `latitude`/`longitude`, `lat`/`lng`, then `lat`/`lon` if the key is absent.

## Counter (settled)

The counter is the shared `iron_lion_seq` sequence modulo 2^bits, and it **stays
lock-free**. Ids are unique while fewer than 2^bits are made per millisecond, and sorted
by encoded millisecond, but in arbitrary order within one. Ruby automatic
minting with a counter instead allocates strictly increasing `(timestamp,
sequence)` pairs on one `Format` instance. This is not necessarily UUID order
within a millisecond. An explicit `created_at` bypasses the automatic counter
and takes random counter bits in both back ends.

## Scope

The SQL back end is PostgreSQL only. For an eligible PostgreSQL table (a `uuid` primary
key with no default), ActiveRecord normally leaves a missing id to the trigger and
reads it back with `RETURNING`. If the format has a `from:` field, a `before_create`
callback assigns the missing id in Ruby. Raw SQL and `insert_all` bypass the callback;
the trigger remains installed for them.

On other databases, there is no IronLion trigger. Instead of relying on a Rails
callback, call `IronLion::UUID.generate(record).to_s` and assign the id before saving,
as shown in the [Rails README example](../README.md#rails-without-postgresql).

## Specs

`:postgresql` examples (and `:active_record` ones, for the installer) each run in a
transaction that is rolled back, with their own schema, so they can run in any order.
