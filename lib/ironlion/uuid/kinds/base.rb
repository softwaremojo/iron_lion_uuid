# frozen_string_literal: true

module IronLion
  module UUID
    module Kinds
      # Defaults for bit-sized fields and the roles used to lay out a format.
      class Base
        KEYWORD = nil
        BUILT_IN_NAME = nil
        DEFAULT_WIDTH = nil
        OPTIONS = [].freeze

        def self.declare(name, width, options)
          yield if width.nil?

          bits = bit_width(name, width)
          validate_options!(name, options)
          [new(name, **options).freeze, bits]
        end

        def self.bit_width(name, width)
          return width if width.is_a?(Integer) && width.between?(1, Layout::PAYLOAD_BITS)

          raise ConfigurationError,
                "#{name} must be 1..#{Layout::PAYLOAD_BITS} bits, not #{width.inspect}"
        end

        def self.validate_options!(name, options)
          allowed = self::OPTIONS
          unknown = options.keys - allowed
          return if unknown.empty?

          accepts = allowed.empty? ? "no options" : allowed.map { "#{it}:" }.join(", ")
          rejected = unknown.map { "#{it}:" }.join(", ")
          message = "#{name} (#{self::SPEC_KIND}) does not understand " \
                    "#{rejected}; it accepts #{accepts}"
          raise ConfigurationError,
                Suggestion.append(message, unknown, allowed, suffix: ":")
        end

        def initialize(_name); end

        def declared_width(bits) = "bits: #{bits}"
        def spec_kind = self.class::SPEC_KIND
        def spec_options = {}
        def spec_attributes(_name) = spec_options
        def resolver = nil
        def decode(raw) = raw

        # Field is a value object: its kind compares by configuration, not identity.
        def ==(other)
          other.instance_of?(self.class) && configuration == other.configuration
        end

        def eql?(other)
          other.instance_of?(self.class) && configuration.eql?(other.configuration)
        end

        def hash = [self.class, configuration].hash

        def clock_source? = false
        def sequence_source? = false
        def random_bits? = false
        def model_number? = false

        protected

        def configuration = [spec_options, resolver]
      end
    end
  end
end
