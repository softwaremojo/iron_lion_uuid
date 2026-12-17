# frozen_string_literal: true

RSpec.describe "IronLion compatibility vectors in PostgreSQL", :postgresql do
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
    when "h3"
      "iron_lion_h3_bits(#{parameter}::text, #{field.fetch(:resolution)}, #{name})"
    when "geohash"
      "iron_lion_geohash_bits(#{parameter}::text, #{field.fetch(:chars)}, #{name})"
    else raise "no deterministic SQL vector encoder for #{field.fetch(:kind)}"
    end
  end

  def sql_input(field, inputs)
    input = inputs.fetch(field.fetch(:name).to_sym)
    field.fetch(:kind) == "h3" && input.is_a?(Integer) ? input.to_s(16) : input.to_s
  end

  CompatibilityVectors.each do |name, vector|
    it "encodes #{name} without invoking the public minting function" do
      db.exec(IronLion::UUID::PostgreSQL::HELPERS)
      fields = vector.fetch(:format).fetch(:fields)
      expressions = fields.each_with_index.map do |field, i|
        deterministic_encoder(field, "$#{i + 1}")
      end
      inputs = fields.map { |field| sql_input(field, vector.fetch(:inputs)) }
      uuid = value("SELECT iron_lion_to_uuid(#{expressions.join(' || ')})", *inputs)

      expect(uuid).to eq(vector.fetch(:uuid))
    end
  end
end
