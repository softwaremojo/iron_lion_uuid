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

  it "rejects non-numeric models when a hash spec has no table_path" do
    json_hash = JSON.parse(JSON.generate(formats[:standard].to_h))

    expect { IronLion::Postgres.new(json_hash).trigger_sql("orders", model: "Order") }
      .to raise_error(IronLion::ConfigurationError, /numeric model id/)
  end

  it "validates the layout without needing lookup metadata" do
    spec = formats[:spatial].to_h
    without_metadata = spec[:fields].map do |field|
      field.except(:record_methods, :coordinate_methods)
    end
    expect { IronLion::Postgres.new(spec.merge(fields: without_metadata)) }
      .not_to raise_error

    fields = spec[:fields].map { it.except(:coordinate_methods) }
    expect(IronLion::Postgres.new(spec.merge(fields: fields)).install_sql)
      .to eq(IronLion::Postgres.new(spec).install_sql)
  end

  CompatibilityVectors.each do |name, vector|
    it "loads the shared #{name} layout" do
      spec = JSON.parse(JSON.generate(vector.fetch(:format)))

      expect { IronLion::Postgres.new(spec) }.not_to raise_error
    end
  end

  describe "invalid specs" do
    { spec_version: [2, 1.0], version: [7, "8"], payload_bits: [121, 122.0] }
      .each do |key, invalid_values|
      it "rejects a missing, wrong, or mistyped #{key}" do
        spec = formats[:minimal].to_h
        [spec.except(key), *invalid_values.map { spec.merge(key => it) }].each do |bad|
          expect { IronLion::Postgres.new(bad) }
            .to raise_error(IronLion::ConfigurationError, /\b#{key}\b/)
        end
      end
    end

    it "rejects a non-Hash, non-Format input" do
      expect { IronLion::Postgres.new("not a format") }
        .to raise_error(IronLion::ConfigurationError, /Format or format/)
    end

    it "rejects a missing, non-array, or empty fields list" do
      spec = formats[:minimal].to_h
      [spec.except(:fields), spec.merge(fields: {}), spec.merge(fields: [])].each do |bad|
        expect { IronLion::Postgres.new(bad) }
          .to raise_error(IronLion::ConfigurationError, /non-empty :fields/)
      end
    end

    it "rejects an unknown field kind" do
      spec = formats[:minimal].to_h
      spec[:fields][0][:kind] = "bogus"

      expect { IronLion::Postgres.new(spec) }
        .to raise_error(IronLion::ConfigurationError, /unknown field kind/)
    end

    it "rejects non-hash field entries and non-string or non-symbol keys" do
      spec = formats[:minimal].to_h

      expect { IronLion::Postgres.new(spec.merge(fields: [nil])) }
        .to raise_error(IronLion::ConfigurationError, /field.*Hash/)
      expect { IronLion::Postgres.new(spec.merge(1 => :bad)) }
        .to raise_error(IronLion::ConfigurationError, /format spec key/)

      spec[:fields][0][1] = :bad
      expect { IronLion::Postgres.new(spec) }
        .to raise_error(IronLion::ConfigurationError, /field 1 key/)
    end

    it "rejects invalidly encoded keys with an encoding diagnostic" do
      spec = formats[:minimal].to_h.merge("\xFF" => true)

      expect { IronLion::Postgres.new(spec) }
        .to raise_error(IronLion::ConfigurationError, /format spec key.*encoding/)
    end

    it "rejects duplicate layout keys even when one spelling has a valid value" do
      spec = formats[:minimal].to_h
      expect { IronLion::Postgres.new({ "version" => 7 }.merge(spec)) }
        .to raise_error(IronLion::ConfigurationError, /duplicate.*version/)

      first, *rest = spec[:fields]
      field = { "bits" => "48" }.merge(first)
      expect { IronLion::Postgres.new(spec.merge(fields: [field, *rest])) }
        .to raise_error(IronLion::ConfigurationError, /field 1.*duplicate.*bits/)
    end

    it "accepts a mix of symbol and string keys when each layout key occurs once" do
      spec = formats[:minimal].to_h
      mixed = spec.except(:version).merge("version" => 8)
      mixed[:fields] = spec[:fields].map { it.except(:bits).merge("bits" => it[:bits]) }

      expect(IronLion::Postgres.new(mixed).install_sql)
        .to eq(IronLion::Postgres.new(spec).install_sql)
    end

    it "rejects missing, malformed, and duplicate field names" do
      spec = formats[:minimal].to_h
      field = spec[:fields][1]
      field.delete(:name)
      expect { IronLion::Postgres.new(spec) }
        .to raise_error(IronLion::ConfigurationError, /field 2.*name/)

      [42, "Uppercase", "bad-name", "", :created_at, "created_at"].each do |name|
        field[:name] = name
        expect { IronLion::Postgres.new(spec) }
          .to raise_error(IronLion::ConfigurationError, /field.*(?:name|created_at)/)
      end
    end

    it "rejects missing and mistyped field kinds as configuration errors" do
      spec = formats[:minimal].to_h
      [nil, 5, false].each do |kind|
        spec[:fields][1][:kind] = kind
        expect { IronLion::Postgres.new(spec) }
          .to raise_error(IronLion::ConfigurationError, /tenant.*kind/)
      end
    end

    it "rejects missing, non-integer, and out-of-range field widths" do
      spec = formats[:minimal].to_h
      [nil, "20", 20.0, 0, -1, 123].each do |bits|
        spec[:fields][1][:bits] = bits
        expect { IronLion::Postgres.new(spec) }
          .to raise_error(IronLion::ConfigurationError, /tenant.*bits/)
      end
    end

    it "rejects missing, non-integer, negative, gapped, and overlapping offsets" do
      spec = formats[:minimal].to_h
      [nil, "48", 48.0, -1, 49, 47, 122].each do |offset|
        spec[:fields][1][:offset] = offset
        expect { IronLion::Postgres.new(spec) }
          .to raise_error(IronLion::ConfigurationError, /tenant.*offset/)
      end
    end

    it "rejects a contiguous layout that underfills or overflows the payload" do
      spec = formats[:minimal].to_h
      [53, 55].each do |bits|
        spec[:fields].last[:bits] = bits
        expect { IronLion::Postgres.new(spec) }
          .to raise_error(IronLion::ConfigurationError, /122 bits/)
      end
    end

    it "requires exactly one time field, in the lead" do
      spec = formats[:minimal].to_h
      time, tenant, = spec[:fields]
      tenant[:kind] = :time
      tenant[:epoch_ms] = 0
      expect { IronLion::Postgres.new(spec) }
        .to raise_error(IronLion::ConfigurationError, /time field/)

      time[:kind] = :value
      time.delete(:epoch_ms)
      expect { IronLion::Postgres.new(spec) }
        .to raise_error(IronLion::ConfigurationError, /leading time field/)
    end

    it "rejects a contiguous layout with its sole time field second" do
      spec = formats[:minimal].to_h
      time, tenant, random = spec[:fields]
      fields = [tenant.merge(offset: 0), time.merge(offset: 20), random]

      expect { IronLion::Postgres.new(spec.merge(fields: fields)) }
        .to raise_error(IronLion::ConfigurationError, /leading time field/)
    end

    it "rejects a second counter field" do
      spec = formats[:standard].to_h
      spec[:fields].last[:kind] = :counter
      expect { IronLion::Postgres.new(spec) }
        .to raise_error(IronLion::ConfigurationError, /counter/)
    end

    it "requires an integer epoch_ms for the time field" do
      spec = formats[:minimal].to_h
      field = spec[:fields].first
      field.delete(:epoch_ms)
      expect { IronLion::Postgres.new(spec) }
        .to raise_error(IronLion::ConfigurationError, /created_at.*epoch_ms/)

      [nil, "0", 0.0].each do |epoch|
        field[:epoch_ms] = epoch
        expect { IronLion::Postgres.new(spec) }
          .to raise_error(IronLion::ConfigurationError, /created_at.*epoch_ms/)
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
        expect { IronLion::Postgres.new(spec) }
          .to raise_error(IronLion::ConfigurationError, /#{name}.*#{key}/)

        invalid_values.each do |value|
          field[key] = value
          expect { IronLion::Postgres.new(spec) }
            .to raise_error(IronLion::ConfigurationError, /#{name}.*#{key}/)
        end
      end
    end

    it "rejects layout settings on unrelated kinds, including explicit nil" do
      spec = formats[:minimal].to_h
      field = spec[:fields].find { it[:name] == :tenant }
      %i[epoch_ms chars resolution].each do |key|
        field[key] = nil
        expect { IronLion::Postgres.new(spec) }
          .to raise_error(IronLion::ConfigurationError, /tenant.*#{key}/)
        field.delete(key)
      end
    end
  end
end
