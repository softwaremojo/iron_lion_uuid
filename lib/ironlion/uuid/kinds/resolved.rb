# frozen_string_literal: true

module IronLion
  module UUID
    module Kinds
      # Fields resolved from a supplied value, record, resolver, or environment.
      class Resolved < Base
        OPTIONS = %i[from].freeze

        attr_reader :resolver

        def initialize(name, **options)
          super(name)
          return unless options.key?(:from)

          @resolver = options[:from]
          return if resolver.respond_to?(:call)

          raise ConfigurationError,
                "#{name} from: must be callable, e.g. -> { Current.#{name}_id }"
        end

        def raw_value(field, generation)
          Resolver.resolve(field, generation.record, generation.values)
        end

        def encode_checked(field, value) = Resolver.fit!(field, encode(field, value))
        def encode_explicit(field, value) = encode_checked(field, value)

        def spec_attributes(name)
          attrs = { **spec_options, record_methods: record_methods(name) }
          attrs[:from] = true if resolver
          attrs
        end

        def record_methods(name) = ["iron_lion_#{name}", "#{name}_id", name.to_s]
        def record_fallback(_record) = nil

        def record_hint(name, record)
          "#{record.class}##{record_methods(name).join(', #')}"
        end

        def env_value(_field, _key, raw) = raw
      end
    end
  end
end
