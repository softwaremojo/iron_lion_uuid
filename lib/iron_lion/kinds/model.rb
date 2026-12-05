# frozen_string_literal: true

module IronLion
  module Kinds
    # The built-in model field: numbers model classes via a ModelTable.
    class Model < Value
      KEYWORD = nil
      BUILT_IN_NAME = :model
      SPEC_KIND = :model
      OPTIONS = %i[from table].freeze

      attr_reader :table

      def initialize(name, table: nil, **)
        super(name, **)
        @table = build_table(table)
      end

      def model_number? = true
      def spec_options = table.path ? { table_path: table.path } : {}
      def record_methods(name) = ["iron_lion_#{name}"]
      def record_fallback(record) = record.class
      def decode(raw) = table.model_for(raw)

      def encode_explicit(field, value)
        # Resolving a class or name can assign a new model number.
        unless value.is_a?(Integer)
          raise InvalidValueError, "#{field.name} must be a model number, not #{value.inspect}"
        end

        super
      end

      def encode(field, value)
        case value
        when Integer then value
        when Module then encode_class(field, value)
        when String, Symbol then table.id_for(value.to_s, capacity: field.max)
        else encode(field, value.class)
        end
      end

      protected

      def configuration = [*super, table]

      private

      def encode_class(field, value)
        # STI subclasses share a table and take their base class's number.
        value = value.base_class if value.respond_to?(:base_class)
        return value.iron_lion_model_id if value.respond_to?(:iron_lion_model_id)
        raise InvalidValueError, "#{value.inspect} is anonymous; only named classes get model ids" unless value.name

        table.id_for(value.name, capacity: field.max)
      end

      def build_table(table)
        case table
        when ModelTable then table
        when nil then ModelTable.default
        when String, Pathname then ModelTable.new(table, assign: ModelTable.default_assign)
        else raise ConfigurationError, "model table: must be a path or an IronLion::ModelTable"
        end
      end
    end
  end
end
