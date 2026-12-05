# frozen_string_literal: true

module IronLion
  module Kinds
    # An H3 cell stored as base cell and digits, at a declared resolution.
    class H3 < Spatial
      KEYWORD = :h3
      SPEC_KIND = :h3
      RANGE = IronLion::H3::RESOLUTIONS
      UNIT = "resolution"

      def bits = IronLion::H3.bits(resolution)
      def spec_options = { resolution: resolution }
      def decode(raw) = IronLion::H3.decode(raw, resolution)
      def encode(field, value) = encode_spatial(field, value) { IronLion::H3.encode(value, resolution) }

      def sql_encode(field, **)
        "iron_lion_h3_bits(coalesce(#{sql_input(field.name)}), #{resolution}, #{literal(field.name)})"
      end

      def sql_row(field) = "iron_lion_row_h3(_row, #{sql_columns(field.name)})"

      private

      def resolution = @precision
    end
  end
end
