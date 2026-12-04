# frozen_string_literal: true

module IronLion
  module Kinds
    # An integer, or a record with an integer id.
    class Value < Resolved
      KEYWORD = :bits
      SPEC_KIND = :value

      def env_value(field, key, raw)
        Integer(raw, 10)
      rescue ArgumentError
        raise InvalidValueError, "ENV[#{key.inspect}] is #{raw.inspect}; #{field.name} needs an integer"
      end

      def encode(field, value)
        return value if value.is_a?(Integer)
        return Integer(value, 10) if value.is_a?(String) && value.match?(/\A\d+\z/)
        return encode(field, value.id) if value.respond_to?(:id) && !value.id.nil?

        raise InvalidValueError,
              "#{field.name} must be an integer (or something with an integer #id), not #{value.inspect}"
      end

      def sql_type = "numeric"

      def sql_encode(field, **)
        "iron_lion_int_bits(coalesce(#{sql_input(field.name)}::numeric), #{field.bits}, #{literal(field.name)})"
      end

      def sql_row(field) = "#{super}::numeric"
    end
  end
end
