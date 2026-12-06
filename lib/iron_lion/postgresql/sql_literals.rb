# frozen_string_literal: true

module IronLion
  # SQL quoting for IronLion::PostgreSQL and IronLion::PostgreSQL::FieldSql.
  module SqlLiterals
    private

    def identifier(name) = %("#{name.to_s.gsub('"', '""')}")

    def literal(value)
      value.nil? ? "''" : "'#{value.to_s.gsub("'", "''")}'"
    end
  end
end
