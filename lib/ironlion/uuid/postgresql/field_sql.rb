# frozen_string_literal: true

module IronLion
  module UUID
    class PostgreSQL
      # Turns a normalized field hash from Format#to_h into PostgreSQL SQL fragments.
      module FieldSql
        extend SqlLiterals

        SQL_TYPES = {
          time: "timestamptz",
          value: "numeric",
          model: "numeric",
          text: "text",
          h3: "text",
          geohash: "text"
        }.freeze

        KNOWN_KINDS = (SQL_TYPES.keys + %i[counter random]).freeze

        module_function

        def sql_type(field) = SQL_TYPES[field[:kind]]

        def row_expression(field)
          case field[:kind]
          when :value then "iron_lion_row(_row, #{sql_columns(field)})::numeric"
          when :model
            "coalesce(iron_lion_row_model(_row, #{sql_columns(field)}), nullif(TG_ARGV[1], '')::numeric)"
          when :text then "iron_lion_row(_row, #{sql_columns(field)})"
          when :h3 then "iron_lion_row_h3(_row, #{sql_columns(field)})"
          when :geohash then row_geohash(field)
          end
        end

        def row_geohash(field)
          direct = "iron_lion_row(_row, #{sql_columns(field)})"
          pairs = field.fetch(:coordinate_methods, Geohash::COORDINATE_METHODS)
          coordinates = coordinate_expressions(field, pairs)
          return direct if coordinates.empty?

          fallbacks = [direct, *coordinates].join(",\n      ")
          "coalesce(#{fallbacks})"
        end

        def coordinate_expressions(field, pairs)
          unless pairs.is_a?(Array) && pairs.all? { |pair| coordinate_pair?(pair) }
            raise ConfigurationError,
                  "#{field[:name]} coordinate_methods must be a list of column-name pairs"
          end

          pairs.map do |pair|
            latitude, longitude = pair.map { |name| "(_row ->> #{coordinate_key(name)})" }
            present = "#{latitude} IS NOT NULL AND #{longitude} IS NOT NULL"
            encode = "iron_lion_geohash(#{latitude}::numeric, " \
                     "#{longitude}::numeric, #{field[:chars]})"
            "CASE WHEN #{present} THEN #{encode} END"
          end
        end

        def coordinate_pair?(pair)
          pair.is_a?(Array) && pair.size == 2 && pair.all? do |name|
            (name.is_a?(String) || name.is_a?(Symbol)) && !name.to_s.empty?
          end
        end

        def coordinate_key(name)
          key = name.to_s
          return literal(key) unless key.match?(/[\\$]/)

          # A dollar sign must not be able to end the outer function body.
          escaped = key.gsub(/[\\$]/) { |char| char == "$" ? '\x24' : "\\\\" }
          "E#{literal(escaped)}"
        end

        def encode_expression(field, time_name:, random_offset:)
          send(:"encode_#{field[:kind]}", field, time_name:, random_offset:)
        end

        def encode_time(field, **)
          now = "floor(extract(epoch FROM coalesce(#{identifier(field[:name])}, clock_timestamp())) * 1000)"
          "iron_lion_int_bits(#{now} - #{field[:epoch_ms]}, #{field[:bits]}, #{literal(field[:name])})"
        end

        def encode_counter(field, time_name:, **)
          wrapped = "nextval('iron_lion_seq') % (2::numeric ^ #{field[:bits]})"
          counted = "iron_lion_int_bits(#{wrapped}, #{field[:bits]}, #{literal(field[:name])})"
          random = "substring(iron_lion_random_bits() FROM 1 FOR #{field[:bits]})"

          "CASE WHEN #{identifier(time_name)} IS NULL THEN #{counted} ELSE #{random} END"
        end

        def encode_random(field, random_offset:, **)
          "substring(_random FROM #{random_offset} FOR #{field[:bits]})"
        end

        def encode_value(field, **)
          "iron_lion_int_bits(coalesce(#{sql_input(field[:name])}::numeric), #{field[:bits]}, #{literal(field[:name])})"
        end

        def encode_model(field, **) = encode_value(field)

        def encode_text(field, **)
          "iron_lion_text_bits(coalesce(#{sql_input(field[:name])}), #{field[:chars]}, #{field[:bits]}, " \
            "#{literal(field[:name])})"
        end

        def encode_h3(field, **)
          "iron_lion_h3_bits(coalesce(#{sql_input(field[:name])}), #{field[:resolution]}, #{literal(field[:name])})"
        end

        def encode_geohash(field, **)
          "iron_lion_geohash_bits(coalesce(#{sql_input(field[:name])}), #{field[:chars]}, #{literal(field[:name])})"
        end

        def sql_columns(field)
          methods = field[:record_methods]
          unless methods.is_a?(Array) && !methods.empty?
            raise ConfigurationError,
                  "#{field[:name]} (#{field[:kind]}) is missing :record_methods in format spec"
          end

          methods.map { literal(it) }.join(", ")
        end

        def sql_input(name) = "#{identifier(name)}, iron_lion_setting(#{literal(name)})"
      end
    end
  end
end
