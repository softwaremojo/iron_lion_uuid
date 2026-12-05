# frozen_string_literal: true

RSpec.describe "IronLion compatibility vectors in Ruby" do
  def build_format(spec)
    IronLion.define do |builder|
      spec.fetch(:fields).each do |field|
        options = declaration_options(field)
        # Mirror the exported marker without consulting the resolver.
        options[:from] = -> { raise "explicit input should win" } if field[:from]
        builder.__send__(field.fetch(:name), **options)
      end
    end
  end

  def declaration_options(field)
    bits = field.fetch(:bits)
    precision = {
      "text" => %i[chars chars],
      "h3" => %i[h3 resolution],
      "geohash" => %i[geohash chars]
    }

    case field.fetch(:kind)
    when "time" then { time: bits, epoch: field.fetch(:epoch_ms) }
    when "counter", "random" then { field.fetch(:kind).to_sym => bits }
    when *precision.keys
      keyword, key = precision.fetch(field.fetch(:kind))
      { keyword => field.fetch(key) }
    when "model"
      # Use an isolated table with no mappings so parse returns the numeric ID.
      { bits:, table: IronLion::ModelTable.new(assign: false) }
    when "value" then { bits: }
    else raise "no Ruby vector declaration for #{field.fetch(:kind)}"
    end
  end

  def entropy_fields(format)
    %i[counter random].flat_map do |kind|
      format.fields.select { |field| field.kind == kind }
    end
  end

  def decoded_value(value)
    case value
    when Time then (value.to_r * 1000).to_i
    when IronLion::Location then value.geohash
    else value
    end
  end

  def encode(format, inputs)
    # The public Ruby generator draws its counter first for an explicit time,
    # then draws each random field in order. Supply only that entropy here.
    draws = entropy_fields(format)
    pending = draws.dup
    allow(SecureRandom).to receive(:random_number) do |limit|
      field = pending.shift or raise "unexpected entropy draw"
      expect(limit).to eq(field.max + 1)
      inputs.fetch(field.name)
    end

    explicit_inputs = inputs.except(*draws.map(&:name))
    format.generate(**explicit_inputs).tap { expect(pending).to be_empty }
  end

  export_cases = %w[
    counter-gap-export spatial-normalized text-max-width time-upper-i128-export
  ]

  CompatibilityVectors.each do |name, vector|
    it "encodes #{name}" do
      format = build_format(vector.fetch(:format))
      expect(encode(format, vector.fetch(:inputs)).to_s).to eq(vector.fetch(:uuid))
    end

    it "decodes #{name}" do
      format = build_format(vector.fetch(:format))
      id = format.parse(vector.fetch(:uuid))
      decoded = id.to_h.transform_values { |value| decoded_value(value) }
      expect(decoded).to eq(vector.fetch(:decoded))
    end

    next unless export_cases.include?(name)

    it "matches the Ruby-exported JSON for #{name}" do
      spec = vector.fetch(:format)
      exported = JSON.generate(build_format(spec).to_h)

      expect(JSON.parse(exported, symbolize_names: true)).to eq(spec)
    end
  end
end
