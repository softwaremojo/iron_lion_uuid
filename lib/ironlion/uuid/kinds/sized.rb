# frozen_string_literal: true

module IronLion
  module UUID
    module Kinds
      # Fields sized by a domain precision rather than a bit count.
      class Sized < Resolved
        def self.declare(name, precision, options)
          unless precision.is_a?(Integer) && self::RANGE.cover?(precision)
            range = self::RANGE
            raise ConfigurationError,
                  "#{name} must be #{self::KEYWORD}: #{range.min}..#{range.max} (#{self::UNIT}), " \
                  "not #{precision.inspect}"
          end

          validate_options!(name, options)
          kind = new(name, precision, **options).freeze
          [kind, kind.bits]
        end

        def initialize(name, precision, **)
          super(name, **)
          @precision = precision
        end

        def declared_width(_bits) = "#{self.class::KEYWORD}: #{@precision}"
      end
    end
  end
end
