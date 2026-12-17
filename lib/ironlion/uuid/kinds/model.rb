# frozen_string_literal: true

module IronLion
  module UUID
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

        def encode(field, value)
          case value
          when Integer then value
          when Module then table.id_for_class(value, capacity: field.max)
          when String, Symbol then table.id_for(value.to_s, capacity: field.max)
          else encode(field, value.class)
          end
        end

        protected

        def configuration = [*super, table]

        private

        def build_table(table)
          case table
          when ModelTable then table
          when nil then ModelTable.default
          when String, Pathname
            ModelTable.new(table, assign: ModelTable.default_assign)
          else
            raise ConfigurationError,
                  "model table: must be a path or an IronLion::UUID::ModelTable"
          end
        end
      end
    end
  end
end
