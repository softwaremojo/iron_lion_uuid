# frozen_string_literal: true

require "json"
require "open3"
require "rbconfig"
require "tmpdir"

RSpec.describe "PostgreSQL SQL generation" do
  let(:formats) do
    memory_table = IronLion::UUID::ModelTable.new
    file_table = IronLion::UUID::ModelTable.new("config/iron_lion.yml")
    {
      minimal: IronLion::UUID.define { tenant bits: 20 },
      standard: IronLion::UUID.define do
        tenant    bits: 16
        model     bits: 8, table: memory_table
        node      bits: 8
        subdomain chars: 5
        sequence  bits: 12
      end,
      custom_names: IronLion::UUID.define do
        minted_at time: 44, epoch: "2026-01-01"
        serial    counter: 10
        salt      random: 4
        shard     bits: 6
      end,
      spatial: IronLion::UUID.define do
        cell h3: 9
        spot geohash: 8
      end,
      with_resolvers: IronLion::UUID.define do
        tenant bits: 16, from: -> { 7 }
        model  bits: 8, table: file_table
        spot   geohash: 6, from: ->(record) { record }
      end,
      no_trailing_random: IronLion::UUID.define do
        node     bits: 70
        sequence bits: 4
      end
    }
  end

  it "embeds the UTC epoch in the same SQL regardless of local zone" do
    script = <<~RUBY
      require "ironlion/uuid"
      format = IronLion::UUID.define { created_at bits: 40, epoch: "1969-05-01" }
      print IronLion::UUID::PostgreSQL.new(format).install_sql
    RUBY
    sql = %w[UTC Australia/Brisbane America/Los_Angeles].map do |zone|
      output, error, status = Open3.capture3(
        { "TZ" => zone }, RbConfig.ruby, "-Ilib", "-e", script
      )
      raise error unless status.success?

      output
    end

    expect(sql.uniq.size).to eq(1)
    expect(sql.first).to include("- -21168000000, 40, 'created_at'")
  end

  it "generates identical install_sql from Format, Ruby hash, and JSON-parsed hash" do
    formats.each_value do |format|
      ruby_hash = format.to_h
      json_hash = JSON.parse(JSON.generate(ruby_hash))
      expected = IronLion::UUID::PostgreSQL.new(format).install_sql

      expect(IronLion::UUID::PostgreSQL.new(ruby_hash).install_sql).to eq(expected)
      expect(IronLion::UUID::PostgreSQL.new(json_hash).install_sql).to eq(expected)
    end
  end

  it "generates identical trigger_sql from Format, Ruby hash, and JSON-parsed hash" do
    format = formats[:standard]
    ruby_hash = format.to_h
    json_hash = JSON.parse(JSON.generate(ruby_hash))
    options = { model: 7, column: "uuid" }
    expected = IronLion::UUID::PostgreSQL.new(format).trigger_sql("orders", **options)

    ruby_sql = IronLion::UUID::PostgreSQL.new(ruby_hash).trigger_sql("orders", **options)
    expect(ruby_sql).to eq(expected)

    json_sql = IronLion::UUID::PostgreSQL.new(json_hash).trigger_sql("orders", **options)
    expect(json_sql).to eq(expected)
  end

  it "resolves model names via table_path when initialized from a JSON-parsed hash" do
    Dir.mktmpdir do |dir|
      path = File.join(dir, "iron_lion.yml")
      format = IronLion::UUID.define { |f| f.model bits: 8, table: path }
      json_hash = JSON.parse(JSON.generate(format.to_h))

      sql = IronLion::UUID::PostgreSQL.new(json_hash).trigger_sql("orders", model: "Order")
      expect(sql).to include("iron_lion_assign_id('id', '1')")
    end
  end

  it "requires an integer model ID when a hash spec has no table_path" do
    json_hash = JSON.parse(JSON.generate(formats[:standard].to_h))
    postgresql = IronLion::UUID::PostgreSQL.new(json_hash)
    ["Order", Class.new, 7.0].each do |model|
      expect { postgresql.trigger_sql("orders", model:) }
        .to raise_error(IronLion::UUID::ConfigurationError, /integer model id/)
    end
  end

  def with_file_backed_model_inputs
    Dir.mktmpdir do |dir|
      path = File.join(dir, "models.yml")
      File.write(path, <<~YAML)
        models:
          Order: 2
          SpecialOrder: 3
          OverrideOrder: 4
          TooLargeOrder: 8
      YAML
      format = IronLion::UUID.define { model bits: 3, table: path }
      [format, format.to_h, JSON.parse(JSON.generate(format.to_h))].each do |input|
        yield IronLion::UUID::PostgreSQL.new(input)
      end
    end
  end

  def define_model_classes
    stub_const("Order", Class.new)
    stub_const("SpecialOrder", Class.new(Order) do
      def self.base_class = Order
    end)
    stub_const("OverrideOrder", Class.new do
      def self.iron_lion_model_id = 7
    end)
    stub_const("SpecialOverrideOrder", Class.new(OverrideOrder) do
      def self.base_class = OverrideOrder
      def self.iron_lion_model_id = 6
    end)
  end

  it "resolves model classes the same way for Format and both hash encodings" do
    define_model_classes

    with_file_backed_model_inputs do |postgresql|
      { Order => 2, SpecialOrder => 2, SpecialOverrideOrder => 7 }.each do |type, id|
        expect(postgresql.trigger_sql("orders", model: type))
          .to include("iron_lion_assign_id('id', '#{id}')")
      end
    end
  end

  it "rejects anonymous model classes before looking them up" do
    with_file_backed_model_inputs do |postgresql|
      expect { postgresql.trigger_sql("orders", model: Class.new) }
        .to raise_error(IronLion::UUID::InvalidValueError, /anonymous/)
    end
  end

  it "preserves exact trigger SQL for model IDs at each boundary" do
    format = IronLion::UUID.define { model bits: 3 }
    valid = [0, 7]
    [format, format.to_h].each do |input|
      postgresql = IronLion::UUID::PostgreSQL.new(input)
      valid.each do |id|
        expect(postgresql.trigger_sql("orders", model: id)).to eq(<<~SQL)
          DROP TRIGGER IF EXISTS iron_lion_id ON "orders";
          CREATE TRIGGER iron_lion_id BEFORE INSERT ON "orders"
            FOR EACH ROW EXECUTE FUNCTION iron_lion_assign_id('id', '#{id}');
        SQL
      end
    end
  end

  it "rejects integer model IDs outside the field bounds" do
    format = IronLion::UUID.define { model bits: 3 }
    invalid = [-1, 8]
    [format, format.to_h].each do |input|
      postgresql = IronLion::UUID::PostgreSQL.new(input)
      invalid.each do |id|
        expect { postgresql.trigger_sql("orders", model: id) }
          .to raise_error(IronLion::UUID::OverflowError, /0\.\.7/)
      end
    end
  end

  it "rejects invalid IDs returned by a model override or the model table" do
    override = Class.new { def self.iron_lion_model_id = 8 }
    non_integer = Class.new { def self.iron_lion_model_id = "7" }
    with_file_backed_model_inputs do |postgresql|
      [override, "TooLargeOrder"].each do |model|
        expect { postgresql.trigger_sql("orders", model:) }
          .to raise_error(IronLion::UUID::OverflowError, /0\.\.7/)
      end
      expect { postgresql.trigger_sql("orders", model: non_integer) }
        .to raise_error(IronLion::UUID::InvalidValueError, /integer/)
    end
  end

  it "requires a model field only when a model argument is supplied" do
    format = formats[:minimal]
    [format, format.to_h].each do |input|
      postgresql = IronLion::UUID::PostgreSQL.new(input)
      expect(postgresql.trigger_sql("orders", model: nil))
        .to include("iron_lion_assign_id('id', '')")
      expect { postgresql.trigger_sql("orders", model: 7) }
        .to raise_error(IronLion::UUID::ConfigurationError, /no model field/)
    end
  end

  it "generates custom coordinate lookup and uses the built-ins when omitted" do
    spec = IronLion::UUID.define { spot geohash: 8 }.to_h
    field = spec[:fields].find { |entry| entry[:kind] == :geohash }
    default_sql = IronLion::UUID::PostgreSQL.new(spec).install_sql

    field.delete(:coordinate_methods)
    expect(IronLion::UUID::PostgreSQL.new(spec).install_sql).to eq(default_sql)

    field[:coordinate_methods] = [%w[north east], %w[backup_north backup_east]]
    custom_sql = IronLion::UUID::PostgreSQL.new(JSON.parse(JSON.generate(spec))).install_sql
    expect(custom_sql).to match(/'north'.*'east'.*'backup_north'.*'backup_east'/m)
    expect(custom_sql).not_to include("_row ->> 'latitude'")
  end

  it "validates malformed coordinate pairs at SQL generation, not construction" do
    spec = IronLion::UUID.define { spot geohash: 8 }.to_h
    field = spec[:fields].find { |entry| entry[:kind] == :geohash }
    field[:coordinate_methods] = [["north"]]

    postgresql = IronLion::UUID::PostgreSQL.new(spec)

    expect { postgresql.install_sql }
      .to raise_error(IronLion::UUID::ConfigurationError, /spot coordinate_methods/)
  end

  it "validates the layout without needing lookup metadata" do
    spec = formats[:spatial].to_h
    without_metadata = spec[:fields].map do |field|
      field.except(:record_methods, :coordinate_methods)
    end
    expect { IronLion::UUID::PostgreSQL.new(spec.merge(fields: without_metadata)) }
      .not_to raise_error

    fields = spec[:fields].map { it.except(:coordinate_methods) }
    expect(IronLion::UUID::PostgreSQL.new(spec.merge(fields: fields)).install_sql)
      .to eq(IronLion::UUID::PostgreSQL.new(spec).install_sql)
  end

  CompatibilityVectors.each do |name, vector|
    it "loads the shared #{name} layout" do
      spec = JSON.parse(JSON.generate(vector.fetch(:format)))

      expect { IronLion::UUID::PostgreSQL.new(spec) }.not_to raise_error
    end
  end

  describe "invalid specs" do
    { spec_version: [2, 1.0], version: [7, "8"], payload_bits: [121, 122.0] }
      .each do |key, invalid_values|
      it "rejects a missing, wrong, or mistyped #{key}" do
        spec = formats[:minimal].to_h
        [spec.except(key), *invalid_values.map { spec.merge(key => it) }].each do |bad|
          expect { IronLion::UUID::PostgreSQL.new(bad) }
            .to raise_error(IronLion::UUID::ConfigurationError, /\b#{key}\b/)
        end
      end
    end

    it "rejects a non-Hash, non-Format input" do
      expect { IronLion::UUID::PostgreSQL.new("not a format") }
        .to raise_error(IronLion::UUID::ConfigurationError, /Format or format/)
    end

    it "rejects a missing, non-array, or empty fields list" do
      spec = formats[:minimal].to_h
      [spec.except(:fields), spec.merge(fields: {}), spec.merge(fields: [])].each do |bad|
        expect { IronLion::UUID::PostgreSQL.new(bad) }
          .to raise_error(IronLion::UUID::ConfigurationError, /non-empty :fields/)
      end
    end

    it "rejects an unknown field kind" do
      spec = formats[:minimal].to_h
      spec[:fields][0][:kind] = "bogus"

      expect { IronLion::UUID::PostgreSQL.new(spec) }
        .to raise_error(IronLion::UUID::ConfigurationError, /unknown field kind/)
    end

    it "rejects non-hash field entries and non-string or non-symbol keys" do
      spec = formats[:minimal].to_h

      expect { IronLion::UUID::PostgreSQL.new(spec.merge(fields: [nil])) }
        .to raise_error(IronLion::UUID::ConfigurationError, /field.*Hash/)
      expect { IronLion::UUID::PostgreSQL.new(spec.merge(1 => :bad)) }
        .to raise_error(IronLion::UUID::ConfigurationError, /format spec key/)

      spec[:fields][0][1] = :bad
      expect { IronLion::UUID::PostgreSQL.new(spec) }
        .to raise_error(IronLion::UUID::ConfigurationError, /field 1 key/)
    end

    it "rejects invalidly encoded keys with an encoding diagnostic" do
      spec = formats[:minimal].to_h.merge("\xFF" => true)

      expect { IronLion::UUID::PostgreSQL.new(spec) }
        .to raise_error(IronLion::UUID::ConfigurationError, /format spec key.*encoding/)
    end

    it "rejects duplicate layout keys even when one spelling has a valid value" do
      spec = formats[:minimal].to_h
      expect { IronLion::UUID::PostgreSQL.new({ "version" => 7 }.merge(spec)) }
        .to raise_error(IronLion::UUID::ConfigurationError, /duplicate.*version/)

      first, *rest = spec[:fields]
      field = { "bits" => "48" }.merge(first)
      expect { IronLion::UUID::PostgreSQL.new(spec.merge(fields: [field, *rest])) }
        .to raise_error(IronLion::UUID::ConfigurationError, /field 1.*duplicate.*bits/)
    end

    it "accepts a mix of symbol and string keys when each layout key occurs once" do
      spec = formats[:minimal].to_h
      mixed = spec.except(:version).merge("version" => 8)
      mixed[:fields] = spec[:fields].map { it.except(:bits).merge("bits" => it[:bits]) }

      expect(IronLion::UUID::PostgreSQL.new(mixed).install_sql)
        .to eq(IronLion::UUID::PostgreSQL.new(spec).install_sql)
    end

    it "rejects missing, malformed, and duplicate field names" do
      spec = formats[:minimal].to_h
      field = spec[:fields][1]
      field.delete(:name)
      expect { IronLion::UUID::PostgreSQL.new(spec) }
        .to raise_error(IronLion::UUID::ConfigurationError, /field 2.*name/)

      [42, "Uppercase", "bad-name", "", :created_at, "created_at"].each do |name|
        field[:name] = name
        expect { IronLion::UUID::PostgreSQL.new(spec) }
          .to raise_error(IronLion::UUID::ConfigurationError, /field.*(?:name|created_at)/)
      end
    end

    it "rejects missing and mistyped field kinds as configuration errors" do
      spec = formats[:minimal].to_h
      [nil, 5, false].each do |kind|
        spec[:fields][1][:kind] = kind
        expect { IronLion::UUID::PostgreSQL.new(spec) }
          .to raise_error(IronLion::UUID::ConfigurationError, /tenant.*kind/)
      end
    end

    it "rejects missing, non-integer, and out-of-range field widths" do
      spec = formats[:minimal].to_h
      [nil, "20", 20.0, 0, -1, 123].each do |bits|
        spec[:fields][1][:bits] = bits
        expect { IronLion::UUID::PostgreSQL.new(spec) }
          .to raise_error(IronLion::UUID::ConfigurationError, /tenant.*bits/)
      end
    end

    it "rejects missing, non-integer, negative, gapped, and overlapping offsets" do
      spec = formats[:minimal].to_h
      [nil, "48", 48.0, -1, 49, 47, 122].each do |offset|
        spec[:fields][1][:offset] = offset
        expect { IronLion::UUID::PostgreSQL.new(spec) }
          .to raise_error(IronLion::UUID::ConfigurationError, /tenant.*offset/)
      end
    end

    it "rejects a contiguous layout that underfills or overflows the payload" do
      spec = formats[:minimal].to_h
      [53, 55].each do |bits|
        spec[:fields].last[:bits] = bits
        expect { IronLion::UUID::PostgreSQL.new(spec) }
          .to raise_error(IronLion::UUID::ConfigurationError, /122 bits/)
      end
    end

    it "requires exactly one time field, in the lead" do
      spec = formats[:minimal].to_h
      time, tenant, = spec[:fields]
      tenant[:kind] = :time
      tenant[:epoch_ms] = 0
      expect { IronLion::UUID::PostgreSQL.new(spec) }
        .to raise_error(IronLion::UUID::ConfigurationError, /time field/)

      time[:kind] = :value
      time.delete(:epoch_ms)
      expect { IronLion::UUID::PostgreSQL.new(spec) }
        .to raise_error(IronLion::UUID::ConfigurationError, /leading time field/)
    end

    it "rejects a contiguous layout with its sole time field second" do
      spec = formats[:minimal].to_h
      time, tenant, random = spec[:fields]
      fields = [tenant.merge(offset: 0), time.merge(offset: 20), random]

      expect { IronLion::UUID::PostgreSQL.new(spec.merge(fields: fields)) }
        .to raise_error(IronLion::UUID::ConfigurationError, /leading time field/)
    end

    it "rejects a second counter field" do
      spec = formats[:standard].to_h
      spec[:fields].last[:kind] = :counter
      expect { IronLion::UUID::PostgreSQL.new(spec) }
        .to raise_error(IronLion::UUID::ConfigurationError, /counter/)
    end

    it "requires an integer epoch_ms for the time field" do
      spec = formats[:minimal].to_h
      field = spec[:fields].first
      field.delete(:epoch_ms)
      expect { IronLion::UUID::PostgreSQL.new(spec) }
        .to raise_error(IronLion::UUID::ConfigurationError, /created_at.*epoch_ms/)

      [nil, "0", 0.0].each do |epoch|
        field[:epoch_ms] = epoch
        expect { IronLion::UUID::PostgreSQL.new(spec) }
          .to raise_error(IronLion::UUID::ConfigurationError, /created_at.*epoch_ms/)
      end
    end

    {
      subdomain: [:standard, :chars, [nil, "5", 5.0, 0, 24, 4]],
      cell: [:spatial, :resolution, [nil, "9", 9.0, -1, 16, 8]],
      spot: [:spatial, :chars, [nil, "8", 8.0, 0, 25, 7]]
    }.each do |name, (format, key, invalid_values)|
      it "rejects a missing, invalid, or width-incompatible #{key} for #{name}" do
        spec = formats[format].to_h
        field = spec[:fields].find { it[:name] == name }
        field.delete(key)
        expect { IronLion::UUID::PostgreSQL.new(spec) }
          .to raise_error(IronLion::UUID::ConfigurationError, /#{name}.*#{key}/)

        invalid_values.each do |value|
          field[key] = value
          expect { IronLion::UUID::PostgreSQL.new(spec) }
            .to raise_error(IronLion::UUID::ConfigurationError, /#{name}.*#{key}/)
        end
      end
    end

    it "rejects layout settings on unrelated kinds, including explicit nil" do
      spec = formats[:minimal].to_h
      field = spec[:fields].find { it[:name] == :tenant }
      %i[epoch_ms chars resolution].each do |key|
        field[key] = nil
        expect { IronLion::UUID::PostgreSQL.new(spec) }
          .to raise_error(IronLion::UUID::ConfigurationError, /tenant.*#{key}/)
        field.delete(key)
      end
    end
  end
end
