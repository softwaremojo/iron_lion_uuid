# frozen_string_literal: true

module IronLion
  module UUID
    module Kinds
      # The clock's sequence in Ruby, a shared sequence in PostgreSQL. An explicit
      # time uses random counter bits instead of advancing either sequence.
      class Counter < Generated
        KEYWORD = :counter
        BUILT_IN_NAME = :sequence
        SPEC_KIND = :counter

        def sequence_source? = true

        private

        def generate_bits(_field, generation) = generation.sequence
      end
    end
  end
end
