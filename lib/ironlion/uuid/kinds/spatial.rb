# frozen_string_literal: true

module IronLion
  module UUID
    module Kinds
      # Spatial values are read directly, without trying a foreign-key reader.
      class Spatial < Sized
        def record_methods(name) = ["iron_lion_#{name}", name.to_s]

        private

        def encode_spatial(field, value)
          yield
        rescue ArgumentError => e
          raise InvalidValueError, "#{field.name} #{value.inspect} #{e.message}"
        end
      end
    end
  end
end
