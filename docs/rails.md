# Rails integration: internals

Read this before changing `lib/ironlion/uuid/railtie.rb`, `lib/ironlion/uuid/installer.rb`,
`lib/ironlion/uuid/record_ids.rb`, `tasks/iron_lion.rake` or `lib/generators/iron_lion/`.
README.md § Rails describes the behaviour users see; this file covers how it is wired.

## Wiring

- `IronLion::UUID::Railtie` points the default model table at `config/iron_lion.yml`. It may
  assign new numbers only when `Rails.env.local?`.
- The Railtie prepends `IronLion::UUID::DatabaseTasks` to ActiveRecord's DatabaseTasks, so
  `migrate` and `load_schema` rerun `IronLion::UUID::Installer`.
- On PostgreSQL, `IronLion::UUID::Installer` installs the functions and adds a trigger to
  each model table whose primary key is a `uuid` with no default. That rule lives
  in `Installer.iron_lion_table?`.
- On those tables, when the format has any `from:` field, `IronLion::UUID::RecordIds`
  (included into `ActiveRecord::Base` by the Railtie) assigns missing ids in Ruby
  before create, because the trigger can't run Ruby resolvers. Raw SQL and
  `insert_all` bypass the callback and still use the trigger for missing ids.
- On other databases, IronLion does not install a trigger. The callback checks
  the primary key's SQL type and default rather than the adapter, so don't rely
  on it for non-PostgreSQL id assignment. Call `IronLion::UUID.generate(record).to_s`
  and assign the id before saving; see the
  [Rails README example](../README.md#rails-without-postgresql).
- `Id#record` and `IronLion::UUID.find` fetch an id's row through its model field.
- The generator (`lib/generators/iron_lion/`) writes the initializer and
  `config/iron_lion.yml`.

## Checking end to end

The spec suite covers everything except the Railtie, the generator and the schema-load
hook. To check those, generate a throwaway app outside the repo
(`rails new … --minimal --database=postgresql`), add this gem by `path:`, then run the
generator, a migration and `bin/rails test`.
