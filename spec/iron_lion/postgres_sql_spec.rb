# frozen_string_literal: true

require "json"
require "open3"
require "rbconfig"
require "tmpdir"

RSpec.describe "Postgres SQL generation" do
  let(:formats) do
    memory_table = IronLion::ModelTable.new
    file_table = IronLion::ModelTable.new("config/iron_lion.yml")
    {
      minimal: IronLion.define { tenant bits: 20 },
      standard: IronLion.define do
        tenant    bits: 16
        model     bits: 8, table: memory_table
        node      bits: 8
        subdomain chars: 5
        sequence  bits: 12
      end,
      custom_names: IronLion.define do
        minted_at time: 44, epoch: "2026-01-01"
        serial    counter: 10
        salt      random: 4
        shard     bits: 6
      end,
      spatial: IronLion.define do
        cell h3: 9
        spot geohash: 8
      end,
      with_resolvers: IronLion.define do
        tenant bits: 16, from: -> { 7 }
        model  bits: 8, table: file_table
        spot   geohash: 6, from: ->(record) { record }
      end,
      no_trailing_random: IronLion.define do
        node     bits: 70
        sequence bits: 4
      end
    }
  end

  it "embeds the UTC epoch in the same SQL regardless of local zone" do
    script = <<~RUBY
      require "iron_lion"
      format = IronLion.define { created_at bits: 40, epoch: "1969-05-01" }
      print IronLion::Postgres.new(format).install_sql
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
      expected = IronLion::Postgres.new(format).install_sql

      expect(IronLion::Postgres.new(ruby_hash).install_sql).to eq(expected)
      expect(IronLion::Postgres.new(json_hash).install_sql).to eq(expected)
    end
  end

  it "generates identical trigger_sql from Format, Ruby hash, and JSON-parsed hash" do
    format = formats[:standard]
    ruby_hash = format.to_h
    json_hash = JSON.parse(JSON.generate(ruby_hash))
    options = { model: 7, column: "uuid" }
    expected = IronLion::Postgres.new(format).trigger_sql("orders", **options)

    ruby_sql = IronLion::Postgres.new(ruby_hash).trigger_sql("orders", **options)
    expect(ruby_sql).to eq(expected)

    json_sql = IronLion::Postgres.new(json_hash).trigger_sql("orders", **options)
    expect(json_sql).to eq(expected)
  end

  it "resolves model names via table_path when initialized from a JSON-parsed hash" do
    Dir.mktmpdir do |dir|
      path = File.join(dir, "iron_lion.yml")
      format = IronLion.define { |f| f.model bits: 8, table: path }
      json_hash = JSON.parse(JSON.generate(format.to_h))

      sql = IronLion::Postgres.new(json_hash).trigger_sql("orders", model: "Order")
      expect(sql).to include("iron_lion_assign_id('id', '1')")
    end
  end

  it "requires an integer model ID when a hash spec has no table_path" do
    json_hash = JSON.parse(JSON.generate(formats[:standard].to_h))
    postgres = IronLion::Postgres.new(json_hash)
    ["Order", Class.new, 7.0].each do |model|
      expect { postgres.trigger_sql("orders", model:) }
        .to raise_error(IronLion::ConfigurationError, /integer model id/)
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
      format = IronLion.define { model bits: 3, table: path }
      [format, format.to_h, JSON.parse(JSON.generate(format.to_h))].each do |input|
        yield IronLion::Postgres.new(input)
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

    with_file_backed_model_inputs do |postgres|
      { Order => 2, SpecialOrder => 2, SpecialOverrideOrder => 7 }.each do |type, id|
        expect(postgres.trigger_sql("orders", model: type))
          .to include("iron_lion_assign_id('id', '#{id}')")
      end
    end
  end

  it "rejects anonymous model classes before looking them up" do
    with_file_backed_model_inputs do |postgres|
      expect { postgres.trigger_sql("orders", model: Class.new) }
        .to raise_error(IronLion::InvalidValueError, /anonymous/)
    end
  end

  it "preserves exact trigger SQL for model IDs at each boundary" do
    format = IronLion.define { model bits: 3 }
    valid = [0, 7]
    [format, format.to_h].each do |input|
      postgres = IronLion::Postgres.new(input)
      valid.each do |id|
        expect(postgres.trigger_sql("orders", model: id)).to eq(<<~SQL)
          DROP TRIGGER IF EXISTS iron_lion_id ON "orders";
          CREATE TRIGGER iron_lion_id BEFORE INSERT ON "orders"
            FOR EACH ROW EXECUTE FUNCTION iron_lion_assign_id('id', '#{id}');
        SQL
      end
    end
  end

  it "rejects integer model IDs outside the field bounds" do
    format = IronLion.define { model bits: 3 }
    invalid = [-1, 8]
    [format, format.to_h].each do |input|
      postgres = IronLion::Postgres.new(input)
      invalid.each do |id|
        expect { postgres.trigger_sql("orders", model: id) }
          .to raise_error(IronLion::OverflowError, /0\.\.7/)
      end
    end
  end

  it "rejects invalid IDs returned by a model override or the model table" do
    override = Class.new { def self.iron_lion_model_id = 8 }
    non_integer = Class.new { def self.iron_lion_model_id = "7" }
    with_file_backed_model_inputs do |postgres|
      [override, "TooLargeOrder"].each do |model|
        expect { postgres.trigger_sql("orders", model:) }
          .to raise_error(IronLion::OverflowError, /0\.\.7/)
      end
      expect { postgres.trigger_sql("orders", model: non_integer) }
        .to raise_error(IronLion::InvalidValueError, /integer/)
    end
  end

  it "requires a model field only when a model argument is supplied" do
    format = formats[:minimal]
    [format, format.to_h].each do |input|
      postgres = IronLion::Postgres.new(input)
      expect(postgres.trigger_sql("orders", model: nil))
        .to include("iron_lion_assign_id('id', '')")
      expect { postgres.trigger_sql("orders", model: 7) }
        .to raise_error(IronLion::ConfigurationError, /no model field/)
    end
  end

  it "generates custom coordinate lookup and uses the built-ins when omitted" do
    spec = IronLion.define { spot geohash: 8 }.to_h
    field = spec[:fields].find { |entry| entry[:kind] == :geohash }
    default_sql = IronLion::Postgres.new(spec).install_sql

    field.delete(:coordinate_methods)
    expect(IronLion::Postgres.new(spec).install_sql).to eq(default_sql)

    field[:coordinate_methods] = [%w[north east], %w[backup_north backup_east]]
    custom_sql = IronLion::Postgres.new(JSON.parse(JSON.generate(spec))).install_sql
    expect(custom_sql).to match(/'north'.*'east'.*'backup_north'.*'backup_east'/m)
    expect(custom_sql).not_to include("_row ->> 'latitude'")
  end

  it "rejects malformed coordinate pairs when generating install SQL" do
    spec = IronLion.define { spot geohash: 8 }.to_h
    field = spec[:fields].find { |entry| entry[:kind] == :geohash }
    field[:coordinate_methods] = [["north"]]

    expect { IronLion::Postgres.new(spec).install_sql }
      .to raise_error(IronLion::ConfigurationError, /spot coordinate_methods/)
  end

  describe "invalid specs" do
    it "rejects an unsupported spec_version" do
      bad = formats[:minimal].to_h.merge(spec_version: 2)

      expect { IronLion::Postgres.new(bad) }
        .to raise_error(IronLion::ConfigurationError, /spec_version/)
    end

    it "rejects a non-Hash, non-Format input" do
      expect { IronLion::Postgres.new("not a format") }
        .to raise_error(IronLion::ConfigurationError, /Format or format/)
    end

    it "rejects an empty fields list" do
      expect { IronLion::Postgres.new(spec_version: 1, fields: []) }
        .to raise_error(IronLion::ConfigurationError, /non-empty :fields/)
    end

    it "rejects an unknown field kind" do
      field = { name: "x", kind: "bogus", bits: 8, offset: 0 }
      bad = { spec_version: 1, fields: [field] }

      expect { IronLion::Postgres.new(bad) }
        .to raise_error(IronLion::ConfigurationError, /unknown field kind/)
    end
  end
end
