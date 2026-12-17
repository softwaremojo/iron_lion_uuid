# frozen_string_literal: true

require "date"
require "fileutils"
require "pathname"
require "securerandom"
require "time"
require "yaml"

require_relative "uuid/version"
require_relative "uuid/errors"
require_relative "uuid/suggestion"
require_relative "uuid/layout"
require_relative "uuid/base36"
require_relative "uuid/h3"
require_relative "uuid/geohash"
require_relative "uuid/postgresql/sql_literals"
require_relative "uuid/kinds"
require_relative "uuid/field"
require_relative "uuid/declaration"
require_relative "uuid/builder"
require_relative "uuid/clock"
require_relative "uuid/model_table"
require_relative "uuid/resolver"
require_relative "uuid/id"
require_relative "uuid/format"
require_relative "uuid/postgresql/field_sql"
require_relative "uuid/postgresql/layout_spec"
require_relative "uuid/postgresql"
require_relative "uuid/installer"
require_relative "uuid/record_ids"

# IronLion is an umbrella for libraries; this one is IronLion::UUID.
module IronLion
  # IronLion::UUID mints time-sortable UUIDv8s that carry the facts you need to
  # debug them: when, which model, which node, which tenant.
  #
  #   IronLion::UUID.configure do
  #     tenant   bits: 20
  #     model    bits: 10
  #     node     bits: 10
  #     sequence bits: 12
  #   end
  #
  #   id = IronLion::UUID.generate(order)
  #   IronLion::UUID.parse(id.to_s).model # => Order
  module UUID
    class << self
      # Sets the organisation's one format. Call once, at boot.
      def configure(&)
        @format = define(&)
      end

      # Builds a format without installing it. Useful for decoding ids from
      # another system: IronLion::UUID.parse(id, format: IronLion::UUID.define { ... }).
      def define(&)
        Builder.build(&)
      end

      def format
        @format or
          raise NotConfiguredError,
                "IronLion has no format yet. Call IronLion::UUID.configure { ... } at boot " \
                "(in Rails: config/initializers/iron_lion.rb)."
      end

      def configured?
        !@format.nil?
      end

      # Mints a new id. Pass the record it is for, and any values IronLion
      # cannot work out for itself.
      def generate(record = nil, **values)
        format.generate(record, **values)
      end

      # Decodes an id. IronLion never guesses the format: it uses the
      # configured one unless you hand it another.
      def parse(input, format: self.format)
        format.parse(input)
      end

      # Finds the record an id belongs to: paste a UUID, get the row.
      def find(input, format: self.format)
        parse(input, format:).record
      end

      # Forgets the configured format. Intended for test suites.
      def reset!
        @format = nil
      end
    end
  end
end

require_relative "uuid/railtie" if defined?(Rails::Railtie)
