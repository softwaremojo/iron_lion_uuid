# frozen_string_literal: true

module IronLion
  module UUID
    module Kinds
      # Random payload bits, drawn from a shared random pool in SQL.
      class Random < Generated
        KEYWORD = :random
        BUILT_IN_NAME = :random
        SPEC_KIND = :random

        def random_bits? = true

        private

        def generate_bits(field, _generation) = SecureRandom.random_number(field.max + 1)
      end
    end
  end
end
