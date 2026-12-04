# frozen_string_literal: true

require_relative "kinds/base"
require_relative "kinds/generated"
require_relative "kinds/resolved"
require_relative "kinds/sized"
require_relative "kinds/spatial"

module IronLion
  # The DSL chooses a kind by keyword, or a built-in name with `bits:`.
  module Kinds
    def self.register(constant)
      require_relative "kinds/#{constant.to_s.gsub(/([a-z0-9])([A-Z])/, '\\1_\\2').downcase}"
      type = const_get(constant, false)
      @keywords[type::KEYWORD] = type if type::KEYWORD
      @names[type::BUILT_IN_NAME] = type if type::BUILT_IN_NAME
    end
    private_class_method :register

    @keywords = {}
    @names = {}
    register :Value
    register :Time
    register :Counter
    register :Random
    register :Text
    register :H3
    register :Geohash
    register :Model
    @keywords.freeze
    @names.freeze

    def self.keywords = @keywords.keys

    def self.for_declaration(name, keyword)
      return @keywords.fetch(keyword) if keyword && keyword != :bits

      @names.fetch(name, Value)
    end
  end
end
