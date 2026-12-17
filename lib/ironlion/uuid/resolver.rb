# frozen_string_literal: true

module IronLion
  module UUID
    # Finds the value for a field, taking the first source that answers:
    #
    #   1. generate(tenant: 7)                      explicit
    #   2. record.iron_lion_tenant, #tenant_id, #tenant
    #                                               the record being identified
    #   3. tenant bits: 20, from: -> { ... }        a resolver in the format
    #   4. ENV["IRON_LION_TENANT"]                  the environment
    #
    # nil never counts as an answer: it means "ask the next source".
    module Resolver
      module_function

      def resolve(field, record, values)
        value = values[field.name]
        value = from_record(field, record) if value.nil?
        value = from_resolver(field, record) if value.nil?
        value = from_env(field) if value.nil?
        raise MissingValueError, missing_message(field, record) if value.nil?

        field.behavior.encode_checked(field, value)
      end

      def env_key(field) = "IRON_LION_#{field.name.upcase}"

      def from_record(field, record)
        return if record.nil?

        field.behavior.record_methods(field.name).each do |method|
          next unless record.respond_to?(method)

          value = record.public_send(method)
          return value unless value.nil?
        end

        field.behavior.record_fallback(record)
      end

      def from_resolver(field, record)
        resolver = field.behavior.resolver or return
        resolver.arity.zero? ? resolver.call : resolver.call(record)
      end

      def from_env(field)
        key = env_key(field)
        raw = ENV.fetch(key, nil) or return
        field.behavior.env_value(field, key, raw)
      end

      def fit!(field, value)
        return value if value.between?(0, field.max)

        raise OverflowError,
              "#{field.name} #{value} does not fit in #{field.bits} bits (0..#{field.max})"
      end

      def missing_message(field, record)
        name = field.name
        record_hint = if record.nil?
                        "(no record was passed)"
                      else
                        field.behavior.record_hint(name, record)
                      end

        resolver_hint = field.behavior.resolver ? "(it returned nil)" : "(none configured)"
        <<~MESSAGE.chomp
          No value for #{name}. IronLion looked in:
            1. IronLion::UUID.generate(#{name}: ...)
            2. the record: #{record_hint}
            3. a resolver: `#{name} #{field.declared_width}, from: -> { ... }` #{resolver_hint}
            4. ENV[#{env_key(field).inspect}]
        MESSAGE
      end
    end
  end
end
