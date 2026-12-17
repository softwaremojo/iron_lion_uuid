# frozen_string_literal: true

module IronLion
  module UUID
    module Kinds
      # An integer, or a record with an integer id.
      class Value < Resolved
        KEYWORD = :bits
        SPEC_KIND = :value

        def encode_explicit(field, value)
          return super if value.is_a?(Integer)

          raise InvalidValueError, "#{field.name} must be an integer, not #{value.inspect}"
        end

        def env_value(field, key, raw)
          Integer(raw, 10)
        rescue ArgumentError
          raise InvalidValueError,
                "ENV[#{key.inspect}] is #{raw.inspect}; #{field.name} needs an integer"
        end

        def encode(field, value)
          return value if value.is_a?(Integer)
          return Integer(value, 10) if value.is_a?(String) && value.match?(/\A\d+\z/)
          return encode(field, value.id) if value.respond_to?(:id) && !value.id.nil?

          raise InvalidValueError,
                "#{field.name} must be an integer (or something with an integer #id), not #{value.inspect}"
        end
      end
    end
  end
end
