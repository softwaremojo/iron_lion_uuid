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
  end
end
