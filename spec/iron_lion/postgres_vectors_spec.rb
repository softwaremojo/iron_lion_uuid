# frozen_string_literal: true

RSpec.describe "IronLion compatibility vectors in Postgres", :postgres do
  def deterministic_encoder(field, parameter)
    bits = field.fetch(:bits)
    name = db.escape_literal(field.fetch(:name).to_s)
    case field.fetch(:kind)
    when "time"
      # Vectors carry exact Unix milliseconds (including values outside the
      # SQL timestamp type); the time encoder packs milliseconds since epoch.
      "iron_lion_int_bits(#{parameter}::numeric - #{field.fetch(:epoch_ms)}, #{bits}, #{name})"
    when "value", "model", "counter", "random"
      "iron_lion_int_bits(#{parameter}::numeric, #{bits}, #{name})"
    when "text"
      "iron_lion_text_bits(#{parameter}::text, #{field.fetch(:chars)}, #{bits}, #{name})"
    else raise "no deterministic SQL vector encoder for #{field.fetch(:kind)}"
    end
  end

  CompatibilityVectors.each do |name, vector|
    it "encodes #{name} without invoking the public minting function" do
      db.exec(IronLion::Postgres::HELPERS)
      fields = vector.fetch(:format).fetch(:fields)
      expressions = fields.each_with_index.map { |field, i| deterministic_encoder(field, "$#{i + 1}") }
      inputs = fields.map { |field| vector.fetch(:inputs).fetch(field.fetch(:name).to_sym).to_s }
      expect(value("SELECT iron_lion_to_uuid(#{expressions.join(' || ')})", *inputs)).to eq(vector.fetch(:uuid))
    end
  end
end
