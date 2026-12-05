# frozen_string_literal: true

module IronLion
  module Kinds
    # A geohash, also resolved from a record's own latitude and longitude.
    class Geohash < Spatial
      KEYWORD = :geohash
      SPEC_KIND = :geohash
      RANGE = IronLion::Geohash::RESOLUTIONS
      UNIT = "chars"

      def bits = IronLion::Geohash.bits(chars)
      def spec_options = { chars: chars }

      def spec_attributes(name)
        super.merge(
          coordinate_methods: IronLion::Geohash::COORDINATE_METHODS.map do |pair|
            pair.map(&:to_s)
          end
        )
      end

      def decode(raw) = IronLion::Geohash.decode(raw, chars)

      def encode(field, value)
        encode_spatial(field, value) { IronLion::Geohash.encode(value, chars) }
      end

      def record_hint(name, record) = "#{super}, or its own #latitude/#longitude"

      def encode_explicit(field, value)
        return super if value.is_a?(String) || value.is_a?(Symbol)

        raise InvalidValueError, "#{field.name} must be a geohash (String or Symbol)"
      end

      def record_fallback(record)
        record if IronLion::Geohash.coordinates(record)
      end

      private

      def chars = @precision
    end
  end
end
