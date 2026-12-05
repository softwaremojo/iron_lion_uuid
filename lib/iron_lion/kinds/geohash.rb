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
      def decode(raw) = IronLion::Geohash.decode(raw, chars)
      def encode(field, value) = encode_spatial(field, value) { IronLion::Geohash.encode(value, chars) }
      def record_hint(name, record) = "#{super}, or its own #latitude/#longitude"

      def record_fallback(record)
        record if IronLion::Geohash.coordinates(record)
      end

      def sql_encode(field, **)
        "iron_lion_geohash_bits(coalesce(#{sql_input(field.name)}), #{chars}, #{literal(field.name)})"
      end

      def sql_row(field)
        "coalesce(#{super}, iron_lion_row_geohash(_row, #{chars}))"
      end

      private

      def chars = @precision
    end
  end
end
