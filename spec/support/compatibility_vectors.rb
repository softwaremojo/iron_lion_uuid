# frozen_string_literal: true

require "json"

module CompatibilityVectors
  PATHS = Dir[File.expand_path("../../test_vectors/*.json", __dir__)].freeze
  raise "no IronLion compatibility vectors found" if PATHS.empty?

  def self.each
    PATHS.each do |path|
      yield File.basename(path, ".json"), JSON.parse(File.read(path), symbolize_names: true)
    end
  end
end
