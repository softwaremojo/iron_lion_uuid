# frozen_string_literal: true

module IronLion
  module UUID
    # Generates the SQL that lets PostgreSQL mint the same ids as Ruby, from the
    # same format (or its Format#to_h spec hash).
    #
    #   postgresql = IronLion::UUID::PostgreSQL.new(IronLion::UUID.format)
    #   execute postgresql.install_sql                  # functions + ironlion_seq
    #   execute postgresql.trigger_sql("orders", model: Order)
    #
    # Inserts that leave the id NULL (as ActiveRecord does) get one from a
    # BEFORE INSERT trigger, which reads values from the row the same way the
    # Ruby resolver reads a record: ironlion_<field>, <field>_id, <field>.
    # Anything the row lacks comes from a database setting such as
    # ironlion.node, which is the database's ENV. The counter field draws from
    # the shared ironlion_seq sequence, so ids are unique across every
    # connection without depending on node bits, while fewer than 2^bits are
    # made per millisecond. Within a millisecond their order is arbitrary.
    #
    # The installed functions:
    #
    #   ironlion_uuid(tenant => 7, ...)  mint an id by hand
    #   ironlion_assign_id()             the trigger function
    class PostgreSQL
      include SqlLiterals

      HELPERS = File.read(File.join(__dir__, "postgresql", "helpers.sql")).freeze

      FUNCTIONS = %w[
        ironlion_uuid ironlion_assign_id ironlion_setting ironlion_missing
        ironlion_int_bits
        ironlion_text_bits ironlion_h3_bits ironlion_geohash ironlion_geohash_bits
        ironlion_random_bits ironlion_to_uuid ironlion_row ironlion_row_h3
        ironlion_row_model
      ].freeze

      attr_reader :format, :spec

      def initialize(format = IronLion::UUID.format)
        if format.is_a?(Format)
          @format = format
          @spec = LayoutSpec.load(format.to_h)
        else
          @format = nil
          @spec = LayoutSpec.load(format)
        end
      end

      # Everything a database needs, safe to run again after the format changes.
      def install_sql
        <<~SQL
          #{HELPERS}
          DROP FUNCTION IF EXISTS ironlion_uuid;

          #{uuid_function}

          #{trigger_function}
        SQL
      end

      def uninstall_sql
        # Older installs still have the two-argument coordinate lookup helper.
        names = FUNCTIONS + ["ironlion_row_geohash(jsonb, integer)"]
        drops = names.map { "DROP FUNCTION IF EXISTS #{it} CASCADE;" }
        "#{drops.join("\n")}\nDROP SEQUENCE IF EXISTS ironlion_seq;\n"
      end

      # Gives a table ids on insert. `model` is the class (or name, or number)
      # whose number goes in the model field; `column` is the id column.
      def trigger_sql(table, model: nil, column: "id")
        <<~SQL
          DROP TRIGGER IF EXISTS ironlion_id ON #{identifier(table)};
          CREATE TRIGGER ironlion_id BEFORE INSERT ON #{identifier(table)}
            FOR EACH ROW EXECUTE FUNCTION ironlion_assign_id(#{literal(column)}, #{literal(model_id(model))});
        SQL
      end

      def drop_trigger_sql(table)
        "DROP TRIGGER IF EXISTS ironlion_id ON #{identifier(table)};\n"
      end

      private

      def inputs = @spec[:fields].select { FieldSql.sql_type(it) }

      def uuid_function
        parameters = inputs.map do |field|
          "#{identifier(field[:name])} #{FieldSql.sql_type(field)} DEFAULT NULL"
        end

        <<~SQL.chomp
          CREATE FUNCTION ironlion_uuid(
            #{parameters.join(",\n  ")}
          ) RETURNS uuid
          LANGUAGE plpgsql VOLATILE AS $ironlion$
          DECLARE
            _random varbit := ironlion_random_bits();
          BEGIN
            RETURN ironlion_to_uuid(
              #{expressions.join(" ||\n    ")}
            );
          END
          $ironlion$;
        SQL
      end

      def trigger_function
        arguments = inputs.filter_map do |field|
          value = FieldSql.row_expression(field) or next
          "#{identifier(field[:name])} => #{value}"
        end

        <<~SQL.chomp
          CREATE OR REPLACE FUNCTION ironlion_assign_id() RETURNS trigger
          LANGUAGE plpgsql AS $ironlion$
          DECLARE
            _row jsonb := to_jsonb(NEW);
            _column text := coalesce(nullif(TG_ARGV[0], ''), 'id');
          BEGIN
            IF _row ->> _column IS NOT NULL THEN
              RETURN NEW;
            END IF;

            RETURN jsonb_populate_record(NEW, jsonb_build_object(_column, ironlion_uuid(
              #{arguments.join(",\n      ")}
            )));
          END
          $ironlion$;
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
                "trigger_sql needs an integer model id for a spec without table_path"

        table = ModelTable.new(path, assign: ModelTable.default_assign)
        return table.id_for_class(model, capacity:) if model.is_a?(Module)

        table.id_for(model.to_s, capacity:)
      end
    end
  end
end
