# frozen_string_literal: true

module IronLion
  module UUID
    module Kinds
      # An H3 cell stored as base cell and digits, at a declared resolution.
      class H3 < Spatial
        KEYWORD = :h3
        SPEC_KIND = :h3
        RANGE = IronLion::UUID::H3::RESOLUTIONS
        UNIT = "resolution"

        def bits = IronLion::UUID::H3.bits(resolution)
        def spec_options = { resolution: resolution }
        def decode(raw) = IronLion::UUID::H3.decode(raw, resolution)

        def encode(field, value)
          encode_spatial(field, value) { IronLion::UUID::H3.encode(value, resolution) }
        end

        private

        def resolution = @precision
      end
    end
  end
end
