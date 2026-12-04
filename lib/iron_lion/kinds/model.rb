# frozen_string_literal: true

module IronLion
  module Kinds
    # The built-in model field shares numeric SQL encoding with a value field.
    # Keep its legacy :value serialization until the backend contract changes.
    class Model < Value
      KEYWORD = nil
      BUILT_IN_NAME = :model
      OPTIONS = %i[from table].freeze

      attr_reader :table

      def initialize(name, table: nil, **)
        super(name, **)
        @table = build_table(table)
      end

      def model_number? = true
      def record_methods(name) = ["iron_lion_#{name}"]
      def record_fallback(record) = record.class
      def decode(raw) = table.model_for(raw)

      def encode(field, value)
        case value
        when Integer then value
        when Module then encode_class(field, value)
        when String, Symbol then table.id_for(value.to_s, capacity: field.max)
        else encode(field, value.class)
        end
      end

      def sql_row(field)
        # The row's own model number wins over the table's, as in Ruby.
        "coalesce(iron_lion_row_model(_row, #{sql_columns(field.name)}), nullif(TG_ARGV[1], '')::numeric)"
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
