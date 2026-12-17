# frozen_string_literal: true

require "json"
require "open3"
require "rbconfig"

RSpec.describe "Defining a format" do
  def layout(format) = format.fields.map { [it.name, it.kind, it.bits] }

  it "implies a leading 48-bit created_at and fills the rest with random" do
    format = IronLion::UUID.define { tenant bits: 20 }

    expected = [
      [:created_at, :time, 48],
      [:tenant, :value, 20],
      [:random, :random, 54]
    ]
    expect(layout(format)).to eq(expected)
  end

  it "lays fields out in declaration order" do
    format = IronLion::UUID.define do
      tenant   bits: 20
      model    bits: 10
      node     bits: 10
      sequence bits: 12
    end

    expect(format.fields.map(&:offset)).to eq([0, 48, 68, 78, 88, 100])
    expect(format.inspect).to eq(
      "#<IronLion::UUID::Format created_at:48 tenant:20 model:10 node:10 sequence:12 random:22>"
    )
  end

  it "gives some field names built-in behaviour" do
    format = IronLion::UUID.define do
      created_at bits: 44
      sequence   bits: 12
      random     bits: 8
    end

    expected = [
      [:created_at, :time, 44],
      [:sequence, :counter, 12],
      [:random, :random, 66]
    ]
    expect(layout(format)).to eq(expected)
  end

  it "lets the kind keyword name any field" do
    format = IronLion::UUID.define do
      minted_at time: 46
      serial    counter: 10
      salt      random: 4
      shard     bits: 6
    end

    expected = [
      [:minted_at, :time, 46],
      [:serial, :counter, 10],
      [:salt, :random, 4],
      [:shard, :value, 6],
      [:random, :random, 56]
    ]
    expect(layout(format)).to eq(expected)
  end

  it "accepts a block parameter instead of instance_eval" do
    format = IronLion::UUID.define { |f| f.tenant bits: 8 }
    expect(format.field_names).to eq(%i[created_at tenant random])
  end

  it "lets names that Object already uses be fields" do
    format = IronLion::UUID.define { display bits: 4 }
    expect(format.field_names).to include(:display)
  end

  it "accepts an epoch as a date string, Time or milliseconds" do
    ["2026-01-01T00:00:00Z", Time.utc(2026), 1_767_225_600_000].each do |epoch|
      format = IronLion::UUID.define { created_at time: 44, epoch: epoch }
      expect(format.to_h[:fields].first[:epoch_ms]).to eq(1_767_225_600_000)
    end
  end

  def epoch_ms_in(zone, expression)
    script = "require 'date'; require 'ironlion/uuid'; " \
             "print IronLion::UUID.define { created_at bits: 40, epoch: #{expression} }.to_h[:fields][0][:epoch_ms]"
    output, error, status = Open3.capture3(
      { "TZ" => zone }, RbConfig.ruby, "-Ilib", "-e", script
    )
    raise error unless status.success?

    Integer(output)
  end

  it "reads date-only string epochs as UTC in every local zone" do
    %w[UTC Australia/Brisbane America/Los_Angeles].each do |zone|
      expect(epoch_ms_in(zone, '"1969-05-01"')).to eq(-21_168_000_000)
    end
  end

  it "reads Date epochs as UTC in every local zone" do
    %w[UTC Australia/Brisbane America/Los_Angeles].each do |zone|
      expect(epoch_ms_in(zone, "Date.new(1969, 5, 1)")).to eq(-21_168_000_000)
    end
  end

  it "reads zone-less date-time strings at their UTC hour" do
    %w[UTC Australia/Brisbane America/Los_Angeles].each do |zone|
      expect(epoch_ms_in(zone, '"1969-05-01 12:30"')).to eq(-21_123_000_000)
    end
  end

  it "preserves explicit zones, Time and DateTime instants, and integer milliseconds" do
    zones = %w[UTC Australia/Brisbane]
    [
      ['"1969-05-01T00:00:00Z"', -21_168_000_000],
      ['"1969-05-01T12:00:00+10:00"', -21_160_800_000],
      ['"1969-05-01 12:00 UTC+10"', -21_160_800_000],
      ['"2026-01-01 12:00 AEDT"', 1_767_229_200_000],
      ['Time.new(1969, 5, 1, 12, 0, 0, "+10:00")', -21_160_800_000],
      ['DateTime.new(1969, 5, 1, 12, 0, 0, "+10:00")', -21_160_800_000],
      ["-21_168_000_000", -21_168_000_000]
    ].each do |expression, expected|
      zones.each do |zone|
        expect(epoch_ms_in(zone, expression)).to eq(expected)
      end
    end
  end

  it "describes itself as data for other back ends" do
    spec = IronLion::UUID.define { node bits: 10 }.to_h

    expect(spec).to include(spec_version: 1, version: 8, payload_bits: 122)
    expect(spec[:fields].first).to eq(
      name: :created_at, kind: :time, bits: 48, offset: 0, epoch_ms: 0
    )
  end

  describe "#to_h back-end contract" do
    let(:contract_fields) do
      table = IronLion::UUID::ModelTable.new("config/iron_lion.yml")
      format = IronLion::UUID.define do
        created_at time: 44, epoch: "2026-01-01"
        tenant     bits: 12, from: -> { 7 }
        model      bits: 8, table: table
        subdomain  chars: 3
        cell       h3: 2
        spot       geohash: 4
        sequence   bits: 8
      end
      format.to_h[:fields].to_h { [it[:name], it] }
    end

    it "serialises value, model, counter, and random fields " \
       "with lookup methods and from: markers" do
      expect(contract_fields[:tenant]).to eq(
        name: :tenant, kind: :value, bits: 12, offset: 44,
        record_methods: %w[iron_lion_tenant tenant_id tenant], from: true
      )
      expect(contract_fields[:model]).to eq(
        name: :model, kind: :model, bits: 8, offset: 56,
        table_path: "config/iron_lion.yml",
        record_methods: %w[iron_lion_model]
      )
      expect(contract_fields[:sequence]).to eq(
        name: :sequence, kind: :counter, bits: 8, offset: 113
      )
      expect(contract_fields[:random]).to eq(
        name: :random, kind: :random, bits: 1, offset: 121
      )
    end

    it "serialises text, h3, and geohash fields " \
       "with their precision and lookup methods" do
      expect(contract_fields[:subdomain]).to include(
        kind: :text, chars: 3,
        record_methods: %w[iron_lion_subdomain subdomain_id subdomain]
      )
      expect(contract_fields[:cell]).to include(
        kind: :h3, resolution: 2, record_methods: %w[iron_lion_cell cell]
      )
      expect(contract_fields[:spot]).to include(
        kind: :geohash, chars: 4, record_methods: %w[iron_lion_spot spot],
        coordinate_methods: [%w[latitude longitude], %w[lat lng], %w[lat lon]]
      )
    end

    it "excludes model table contents and omits table_path for in-memory tables" do
      table = IronLion::UUID::ModelTable.new
      table.id_for("Order")
      format = IronLion::UUID.define { model bits: 8, table: table }

      model_spec = format.to_h[:fields].find { it[:name] == :model }
      expect(model_spec).not_to have_key(:table_path)
      expect(JSON.generate(format.to_h)).not_to include("Order")
    end
  end

  describe "mistakes" do
    def rejects(message, &)
      expect { IronLion::UUID.define(&) }.to raise_error(IronLion::UUID::ConfigurationError, message)
    end

    it { rejects(/\Atenant needs a width, e.g. `tenant bits: 16`\z/) { tenant } }

    it do
      rejects(/tenant needs a width, e.g. `tenant bits: 16`. Did you mean bits:\?\z/) do
        tenant bit: 20
      end
    end

    it { rejects(/\Atenant needs a width, e.g. `tenant bits: 16`\z/) { tenant size: 20 } }
    it { rejects(/give it exactly one kind/) { tenant bits: 4, counter: 4 } }

    it do
      rejects(/understand epoc:; it accepts epoch:. Did you mean epoch:\?\z/) do
        created_at bits: 40, epoc: 0
      end
    end

    it do
      rejects(/does not understand start:; it accepts epoch:\z/) do
        created_at bits: 40, start: 0
      end
    end

    it do
      rejects(/node \(value\) does not understand table:/) do
        node bits: 4, table: "x.yml"
      end
    end

    it { rejects(/must be 1..122 bits/) { tenant bits: 0 } }
    it { rejects(/positional arguments/) { tenant 20 } }
    it { rejects(/tenant declared more than once/) { tenant bits: 4; tenant bits: 4 } }
    it { rejects(/one time field/) { created_at bits: 40; minted_at time: 40 } }

    it do
      rejects(/created_at must be declared first/) do
        tenant bits: 4
        created_at bits: 40
      end
    end

    it { rejects(/at most one counter/) { sequence bits: 4; serial counter: 4 } }
    it { rejects(/= 126 bits.*trim 4/) { tenant bits: 78 } }
    it { rejects(/declare `random` last/) { random bits: 4; node bits: 4 } }
    it { rejects(/reserved/) { to_s bits: 4 } }
    it { rejects(/from: must be callable/) { tenant bits: 4, from: 3 } }
    it { rejects(/not a date/) { created_at time: 44, epoch: "someday" } }
    it { rejects(/not a date/) { created_at time: 44, epoch: "2026-01-01 12:00 NOZONE" } }
    it { rejects(/not a date/) { created_at time: 44, epoch: "2026-01-01 12:00 +99:00" } }
    it { rejects(/not a date/) { created_at time: 44, epoch: "2026-01-01 12:00 UTC+25" } }

    it "lists Date among valid epoch inputs" do
      rejects(/must be a Time, a Date, a date string or Unix milliseconds/) do
        created_at time: 44, epoch: Object.new
      end
    end

    it { rejects(/needs a block/) }
  end
end
