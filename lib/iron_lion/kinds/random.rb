# frozen_string_literal: true

module IronLion
  module Kinds
    # Random payload bits, drawn from a shared random pool in SQL.
    class Random < Generated
      KEYWORD = :random
      BUILT_IN_NAME = :random
      SPEC_KIND = :random

      def random_bits? = true

      def sql_encode(field, random_offset:, **)
        "substring(_random FROM #{random_offset} FOR #{field.bits})"
      end

      private

      def generate_bits(field, _generation) = SecureRandom.random_number(field.max + 1)
    end
  end
end
