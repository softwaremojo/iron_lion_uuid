# frozen_string_literal: true

module IronLion
  module Kinds
    # Alphanumeric text packed in bijective base 36.
    class Text < Sized
      KEYWORD = :chars
      SPEC_KIND = :text
      RANGE = 1..23
      UNIT = "chars"

      def bits = Base36.bits(chars)
      def spec_options = { chars: chars }
      def decode(raw) = Base36.decode(raw)

      def encode_explicit(field, value)
        return super if value.is_a?(String) || value.is_a?(Symbol)

        raise InvalidValueError, "#{field.name} must be text (String or Symbol)"
      end

      def encode(field, value)
        return encode(field, value.id) if !value.is_a?(String) && !value.is_a?(Symbol) && value.respond_to?(:id)

        Base36.encode(value, chars)
      rescue ArgumentError => e
        raise InvalidValueError, "#{field.name} #{value.inspect} #{e.message}"
      end

      private

      def chars = @precision
    end
  end
end
