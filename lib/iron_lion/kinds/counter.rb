# frozen_string_literal: true

module IronLion
  module Kinds
    # The clock's sequence in Ruby, a shared sequence in Postgres. An explicit
    # time uses random counter bits instead of advancing either sequence.
    class Counter < Generated
      KEYWORD = :counter
      BUILT_IN_NAME = :sequence
      SPEC_KIND = :counter

      def sequence_source? = true

      def sql_encode(field, time_name:, **)
        wrapped = "nextval('iron_lion_seq') % (2::numeric ^ #{field.bits})"
        counted = "iron_lion_int_bits(#{wrapped}, #{field.bits}, #{literal(field.name)})"
        random = "substring(iron_lion_random_bits() FROM 1 FOR #{field.bits})"

        "CASE WHEN #{identifier(time_name)} IS NULL THEN #{counted} ELSE #{random} END"
      end

      private

      def generate_bits(_field, generation) = generation.sequence
    end
  end
end
