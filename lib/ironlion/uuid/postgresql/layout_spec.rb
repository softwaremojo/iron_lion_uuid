# frozen_string_literal: true

module IronLion
  module UUID
    class PostgreSQL
      # Validates the v1 wire layout separately from SQL lookup metadata.
      module LayoutSpec
        HEADER = {
          spec_version: Format::SPEC_VERSION,
          version: Layout::VERSION,
          payload_bits: Layout::PAYLOAD_BITS
        }.freeze
        SPEC_KEYS = (HEADER.keys + [:fields]).freeze

        PRECISIONS = {
          text: [:chars, Kinds::Text::RANGE, Base36.method(:bits)].freeze,
          h3: [:resolution, H3::RESOLUTIONS, H3.method(:bits)].freeze,
          geohash: [:chars, Geohash::RESOLUTIONS, Geohash.method(:bits)].freeze
        }.freeze
        LAYOUT_OPTIONS = ([:epoch_ms] + PRECISIONS.values.map(&:first)).uniq.freeze
        FIELD_KEYS = (%i[name kind bits offset] + LAYOUT_OPTIONS).freeze

        module_function

        def load(raw)
          unless raw.is_a?(Hash)
            raise ConfigurationError,
                  "expected an IronLion::UUID::Format or format spec Hash, not #{raw.class}"
          end

          spec = symbolize_keys(raw, "format spec", SPEC_KEYS)
          validate_header!(spec)
          fields = normalize_fields(spec[:fields])
          validate_layout!(fields)
          spec.merge(fields: fields)
        end

        def validate_header!(spec)
          HEADER.each do |key, value|
            actual = spec[key]
            next if value.eql?(actual)

            raise ConfigurationError,
                  "format spec #{key} must be #{value}, got #{actual.inspect}"
          end
        end

        def normalize_fields(fields)
          unless fields.is_a?(Array) && !fields.empty?
            raise ConfigurationError, "format spec must include a non-empty :fields array"
          end

          fields.each_with_index.map { |field, index| normalize_field(field, index + 1) }
        end

        def normalize_field(raw, position)
          label = "field #{position}"
          raise ConfigurationError, "#{label} in format spec must be a Hash" unless raw.is_a?(Hash)

          field = symbolize_keys(raw, label, FIELD_KEYS)
          name = field_name(field[:name], label)
          kind = field_kind(field[:kind], name)
          field.merge(name: name, kind: kind)
        end

        def symbolize_keys(hash, label, layout_keys)
          normalized = {}
          hash.each do |key, value|
            symbol = symbolize_key(key, label)
            if normalized.key?(symbol) && layout_keys.include?(symbol)
              raise ConfigurationError, "#{label} has duplicate layout key #{symbol.inspect}"
            end

            normalized[symbol] = value
          end
          normalized
        end

        def symbolize_key(key, label)
          return key if key.is_a?(Symbol)
          return symbolize_string(key, label) if key.is_a?(String)

          raise ConfigurationError, "#{label} key must be a String or Symbol, got #{key.inspect}"
        end

        def symbolize_string(key, label)
          return key.to_sym if key.valid_encoding?

          raise ConfigurationError, "#{label} key #{key.inspect} has invalid encoding"
        end

        def field_name(value, label)
          name = value.to_s if value.is_a?(String) || value.is_a?(Symbol)
          return name if name&.ascii_only? && Declaration::NAME.match?(name)

          raise ConfigurationError, "#{label} has invalid name #{value.inspect} (use snake_case)"
        end

        def field_kind(value, name)
          value = value.to_sym if value.is_a?(String) && value.ascii_only?
          return value if FieldSql::KNOWN_KINDS.include?(value)

          raise ConfigurationError, "field #{name}: unknown field kind #{value.inspect}"
        end

        def validate_layout!(fields)
          validate_field_order!(fields)
          offset = 0
          fields.each do |field|
            validate_position!(field, offset)
            validate_options!(field)
            offset += field[:bits]
          end
          return if offset == Layout::PAYLOAD_BITS

          raise ConfigurationError,
                "format layout must fill #{Layout::PAYLOAD_BITS} bits, got #{offset}"
        end

        def validate_field_order!(fields)
          unless fields.first[:kind] == :time && fields.one? { it[:kind] == :time }
            raise ConfigurationError, "format must have exactly one leading time field"
          end
          if fields.count { it[:kind] == :counter } > 1
            raise ConfigurationError, "format accepts at most one counter field"
          end

          duplicates = fields.map { it[:name] }.tally.select { |_name, count| count > 1 }
          return if duplicates.empty?

          raise ConfigurationError, "duplicate field names: #{duplicates.keys.join(', ')}"
        end

        def validate_position!(field, offset)
          name, bits, actual = field.values_at(:name, :bits, :offset)
          unless bits.is_a?(Integer) && bits.between?(1, Layout::PAYLOAD_BITS)
            raise ConfigurationError,
                  "field #{name}: bits must be in 1..#{Layout::PAYLOAD_BITS}, got #{bits.inspect}"
          end
          return if offset.eql?(actual)

          raise ConfigurationError,
                "field #{name}: offset must be #{offset}, got #{actual.inspect}"
        end

        def validate_options!(field)
          precision = PRECISIONS[field[:kind]]
          key = field[:kind] == :time ? :epoch_ms : precision&.first
          unexpected = (field.keys & LAYOUT_OPTIONS) - [key]
          unless unexpected.empty?
            raise ConfigurationError,
                  "field #{field[:name]} (#{field[:kind]}) does not accept #{unexpected.join(', ')}"
          end

          validate_epoch!(field) if key == :epoch_ms
          validate_precision!(field, *precision) if precision
        end

        def validate_epoch!(field)
          epoch = field[:epoch_ms]
          return if epoch.is_a?(Integer)

          raise ConfigurationError,
                "field #{field[:name]}: epoch_ms must be an Integer, got #{epoch.inspect}"
        end

        def validate_precision!(field, key, range, width_for)
          name, bits = field.values_at(:name, :bits)
          value = field[key]
          unless value.is_a?(Integer) && range.cover?(value)
            raise ConfigurationError,
                  "field #{name}: #{key} must be an Integer in #{range}, got #{value.inspect}"
          end

          expected = width_for.call(value)
          return if bits == expected

          raise ConfigurationError,
                "field #{name}: #{key} #{value} requires #{expected} bits, got #{bits}"
        end
      end
      private_constant :LayoutSpec
    end
  end
end
