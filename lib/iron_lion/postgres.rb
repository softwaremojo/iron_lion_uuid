# frozen_string_literal: true

module IronLion
  # Generates the SQL that lets Postgres mint the same ids as Ruby, from the
  # same format (or its Format#to_h spec hash).
  #
  #   postgres = IronLion::Postgres.new(IronLion.format)
  #   execute postgres.install_sql                  # functions + iron_lion_seq
  #   execute postgres.trigger_sql("orders", model: Order)
  #
  # Inserts that leave the id NULL (as ActiveRecord does) get one from a
  # BEFORE INSERT trigger, which reads values from the row the same way the
  # Ruby resolver reads a record: iron_lion_<field>, <field>_id, <field>.
  # Anything the row lacks comes from a database setting such as
  # iron_lion.node, which is the database's ENV. The counter field draws from
  # the shared iron_lion_seq sequence, so ids are unique across every
  # connection without depending on node bits, while fewer than 2^bits are
  # made per millisecond. Within a millisecond their order is arbitrary.
  #
  # The installed functions:
  #
  #   iron_lion_uuid(tenant => 7, ...)  mint an id by hand
  #   iron_lion_assign_id()             the trigger function
  class Postgres
    include SqlLiterals

    HELPERS = File.read(File.join(__dir__, "postgres", "helpers.sql")).freeze

    FUNCTIONS = %w[
      iron_lion_uuid iron_lion_assign_id iron_lion_setting iron_lion_missing
      iron_lion_int_bits
      iron_lion_text_bits iron_lion_h3_bits iron_lion_geohash iron_lion_geohash_bits
      iron_lion_random_bits iron_lion_to_uuid iron_lion_row iron_lion_row_h3
      iron_lion_row_model
    ].freeze

    attr_reader :format, :spec

    def initialize(format = IronLion.format)
      if format.is_a?(Format)
        @format = format
        @spec = normalize_spec(format.to_h)
      else
        @format = nil
        @spec = normalize_spec(format)
      end
    end

    # Everything a database needs, safe to run again after the format changes.
    def install_sql
      <<~SQL
        #{HELPERS}
        DROP FUNCTION IF EXISTS iron_lion_uuid;

        #{uuid_function}

        #{trigger_function}
      SQL
    end

    def uninstall_sql
      # Older installs still have the two-argument coordinate lookup helper.
      names = FUNCTIONS + ["iron_lion_row_geohash(jsonb, integer)"]
      drops = names.map { "DROP FUNCTION IF EXISTS #{it} CASCADE;" }
      "#{drops.join("\n")}\nDROP SEQUENCE IF EXISTS iron_lion_seq;\n"
    end

    # Gives a table ids on insert. `model` is the class (or name, or number)
    # whose number goes in the model field; `column` is the id column.
    def trigger_sql(table, model: nil, column: "id")
      <<~SQL
        DROP TRIGGER IF EXISTS iron_lion_id ON #{identifier(table)};
        CREATE TRIGGER iron_lion_id BEFORE INSERT ON #{identifier(table)}
          FOR EACH ROW EXECUTE FUNCTION iron_lion_assign_id(#{literal(column)}, #{literal(model_id(model))});
      SQL
    end

    def drop_trigger_sql(table)
      "DROP TRIGGER IF EXISTS iron_lion_id ON #{identifier(table)};\n"
    end

    private

    def inputs = @spec[:fields].select { FieldSql.sql_type(it) }

    def uuid_function
      parameters = inputs.map do |field|
        "#{identifier(field[:name])} #{FieldSql.sql_type(field)} DEFAULT NULL"
      end

      <<~SQL.chomp
        CREATE FUNCTION iron_lion_uuid(
          #{parameters.join(",\n  ")}
        ) RETURNS uuid
        LANGUAGE plpgsql VOLATILE AS $iron_lion$
        DECLARE
          _random varbit := iron_lion_random_bits();
        BEGIN
          RETURN iron_lion_to_uuid(
            #{expressions.join(" ||\n    ")}
          );
        END
        $iron_lion$;
      SQL
    end

    def trigger_function
      arguments = inputs.filter_map do |field|
        value = FieldSql.row_expression(field) or next
        "#{identifier(field[:name])} => #{value}"
      end

      <<~SQL.chomp
        CREATE OR REPLACE FUNCTION iron_lion_assign_id() RETURNS trigger
        LANGUAGE plpgsql AS $iron_lion$
        DECLARE
          _row jsonb := to_jsonb(NEW);
          _column text := coalesce(nullif(TG_ARGV[0], ''), 'id');
        BEGIN
          IF _row ->> _column IS NOT NULL THEN
            RETURN NEW;
          END IF;

          RETURN jsonb_populate_record(NEW, jsonb_build_object(_column, iron_lion_uuid(
            #{arguments.join(",\n      ")}
          )));
        END
        $iron_lion$;
      SQL
    end

    # Random fields take consecutive runs of bits from the same random pool.
    def expressions
      pool = 1
      time_name = @spec[:fields].first[:name]
      @spec[:fields].map do |field|
        expression = FieldSql.encode_expression(field, time_name:, random_offset: pool)
        pool += field[:bits] if field[:kind] == :random
        expression
      end
    end

    def model_id(model)
      return if model.nil?

      field = @spec[:fields].find { |entry| entry[:kind] == :model } or
        raise ConfigurationError,
              "this format has no model field, so trigger_sql takes no model:"

      bits = field[:bits]
      capacity = (1 << bits) - 1
      id = model.is_a?(Integer) ? model : resolve_model_id(model, field, capacity:)
      raise InvalidValueError, "trigger_sql needs an integer model id, got #{id.inspect}" unless
        id.is_a?(Integer)
      raise OverflowError, "model #{id} does not fit in #{bits} bits (0..#{capacity})" unless
        id.between?(0, capacity)

      id
    end

    def resolve_model_id(model, field, capacity:)
      return @format.model_id(model) if @format

      path = field[:table_path] or
        raise ConfigurationError,
              "trigger_sql needs a numeric model id when initialized from a spec without table_path"

      table = ModelTable.new(path, assign: ModelTable.default_assign)
      return table.id_for_class(model, capacity:) if model.is_a?(Module)

      table.id_for(model.to_s, capacity:)
    end

    def normalize_spec(raw)
      unless raw.is_a?(Hash)
        raise ConfigurationError,
              "expected an IronLion::Format or format spec Hash, not #{raw.class}"
      end

      spec = raw.transform_keys(&:to_sym)
      validate_spec_version!(spec)
      spec.merge(fields: normalize_fields(spec[:fields]))
    end

    def validate_spec_version!(spec)
      version = spec[:spec_version]
      return if version == Format::SPEC_VERSION

      raise ConfigurationError,
            "unsupported format spec_version #{version.inspect} (expected #{Format::SPEC_VERSION})"
    end

    def normalize_fields(fields)
      unless fields.is_a?(Array) && !fields.empty?
        raise ConfigurationError, "format spec must include a non-empty :fields array"
      end

      fields.map { normalize_field(it) }
    end

    def normalize_field(raw)
      unless raw.is_a?(Hash)
        raise ConfigurationError,
              "each field in format spec must be a Hash"
      end

      field = raw.transform_keys(&:to_sym)
      kind = field[:kind]&.to_sym
      unless FieldSql::KNOWN_KINDS.include?(kind)
        raise ConfigurationError,
              "unknown field kind #{field[:kind].inspect} in format spec"
      end

      field.merge(name: field[:name].to_s, kind: kind)
    end
  end
end
