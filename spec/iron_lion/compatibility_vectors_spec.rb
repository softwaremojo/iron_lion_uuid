# frozen_string_literal: true

RSpec.describe "IronLion compatibility vectors in Ruby" do
  def build_format(spec)
    IronLion.define do |builder|
      spec.fetch(:fields).each do |field|
        options = declaration_options(field)
        builder.__send__(field.fetch(:name), **options)
      end
    end
  end

  def declaration_options(field)
    bits = field.fetch(:bits)
    case field.fetch(:kind)
    when "time" then { time: bits, epoch: field.fetch(:epoch_ms) }
    when "counter" then { counter: bits }
    when "random" then { random: bits }
    when "h3" then { h3: field.fetch(:resolution) }
    when "geohash" then { geohash: field.fetch(:chars) }
    when "value" then value_options(field, bits)
    else raise "no Ruby vector declaration for #{field.fetch(:kind)}"
    end
  end

  def value_options(field, bits)
    # Mirror the exported marker without consulting the resolver.
    { bits: }.tap { |options| options[:from] = -> { raise "explicit input should win" } if field[:from] }
  end

  def entropy_fields(format)
    %i[counter random].flat_map { |kind| format.fields.select { |field| field.kind == kind } }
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
    format.generate(**inputs.except(*draws.map(&:name))).tap { expect(pending).to be_empty }
  end

  export_cases = %w[counter-gap-export spatial-normalized]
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
      expect(JSON.parse(JSON.generate(build_format(spec).to_h), symbolize_names: true)).to eq(spec)
    end
  end
end
