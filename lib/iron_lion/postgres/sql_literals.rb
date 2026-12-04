# frozen_string_literal: true

module IronLion
  # SQL quoting shared by the Postgres generator and kind expressions.
  module SqlLiterals
    private

    def identifier(name) = %("#{name.to_s.gsub('"', '""')}")

    def literal(value)
      value.nil? ? "''" : "'#{value.to_s.gsub("'", "''")}'"
    end
  end
end
