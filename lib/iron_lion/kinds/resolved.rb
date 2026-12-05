# frozen_string_literal: true

module IronLion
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

        raise ConfigurationError, "#{name} from: must be callable, e.g. -> { Current.#{name}_id }"
      end

      def raw_value(field, generation) = Resolver.resolve(field, generation.record, generation.values)

      def record_methods(name) = ["iron_lion_#{name}", "#{name}_id", name.to_s]
      def record_fallback(_record) = nil
      def record_hint(name, record) = "#{record.class}##{record_methods(name).join(', #')}"
      def env_value(_field, _key, raw) = raw

      def sql_type = "text"
      def sql_row(field) = "iron_lion_row(_row, #{sql_columns(field.name)})"

      private

      def sql_columns(name) = record_methods(name).map { literal(_1) }.join(", ")
      def sql_input(name) = "#{identifier(name)}, iron_lion_setting(#{literal(name)})"
    end
  end
end
