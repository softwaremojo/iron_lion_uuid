# frozen_string_literal: true

RSpec.describe IronLion::UUID::Format, "#encode" do
  let(:table) { IronLion::UUID::ModelTable.new }
  let(:format) do
    model_table = table
    IronLion::UUID.define do
      created_at time: 106
      tenant bits: 4, from: -> { raise "cannot resolve during encoding" }
      node bits: 4
      model bits: 4, table: model_table
      sequence counter: 2
      random bits: 2
    end
  end
  let(:values) do
    { created_at: 12_345, tenant: 3, node: 5, model: 7, sequence: 0, random: 3 }
  end

  it "encodes the same UUID for the same fully resolved values" do
    id = format.encode(**values)
    same_instant = Time.utc(1970, 1, 1, 0, 0, Rational(12_345, 1000))
    expect(format.encode(**values, created_at: same_instant)).to eq(id)
    expect(id.to_h).to eq(values.merge(created_at: same_instant))
  end

  %i[created_at tenant node model sequence random].each do |field|
    it "requires #{field} explicitly" do
      with_env("IRON_LION_NODE" => "5") do
        expect { format.encode(**values.except(field)) }
          .to raise_error(IronLion::UUID::MissingValueError, /\b#{field}\b/)
      end
    end
  end

  it "rejects unknown fields" do
    expect { format.encode(**values, tyop: 1) }
      .to raise_error(IronLion::UUID::UnknownFieldError, /tyop/)
  end

  invalid_types = ["1", 1.0, nil]
  out_of_range = [-1, 4]

  %i[sequence random].each do |field|
    invalid_types.each do |invalid|
      it "rejects #{invalid.inspect} as a value for #{field}" do
        expect { format.encode(**values, field => invalid) }
          .to raise_error(IronLion::UUID::InvalidValueError, /#{field}.*integer/)
      end
    end

    out_of_range.each do |outside|
      it "rejects #{field} outside its bit range (#{outside})" do
        expect { format.encode(**values, field => outside) }
          .to raise_error(IronLion::UUID::OverflowError, /#{field}.*0\.\.3/)
      end
    end

    it "still disallows #{field} when minting" do
      expect { format.generate(tenant: 3, node: 5, model: 7, **{ field => 1 }) }
        .to raise_error(IronLion::UUID::InvalidValueError, /#{field} is generated/)
    end
  end

  it "requires a resolved model number without assigning one" do
    expect { format.encode(**values, model: "Shop::Order") }
      .to raise_error(IronLion::UUID::InvalidValueError, /model.*integer/)
    expect(table.to_h).to be_empty
  end

  it "requires even the implicit trailing random field" do
    implicit = IronLion::UUID.define { tenant bits: 4 }
    expect { implicit.encode(created_at: 12_345, tenant: 3) }
      .to raise_error(IronLion::UUID::MissingValueError, /random/)
  end

  it "requires a resolved timestamp rather than a date or time-like object" do
    [Date.new(2026, 1, 1), Data.define(:to_time).new(nil)].each do |input|
      expect { format.encode(**values, created_at: input) }
        .to raise_error(IronLion::UUID::InvalidValueError, /Time or Unix milliseconds/)
    end
  end

  it "requires a resolved number rather than a record or numeric text" do
    [Data.define(:id).new(3), "3"].each do |input|
      expect { format.encode(**values, tenant: input) }
        .to raise_error(IronLion::UUID::InvalidValueError, /tenant.*integer/)
    end
  end

  context "with text and spatial fields" do
    let(:format) do
      IronLion::UUID.define do
        tag chars: 3
        cell h3: 9
        location geohash: 4
      end
    end
    let(:values) do
      { created_at: 12_345, tag: "0ab", cell: "8928308280fffff",
        location: "9q8y", random: 0 }
    end

    it "round-trips text, an H3 cell, and a geohash" do
      id = format.parse(format.encode(**values).to_s)
      expect(id.to_h).to include(tag: "0ab", cell: "8928308280fffff")
      expect(id.location.geohash).to eq("9q8y")
    end

    it "requires text rather than a record with a text id" do
      record = Data.define(:id).new("0ab")
      expect { format.encode(**values, tag: record) }
        .to raise_error(IronLion::UUID::InvalidValueError, /tag.*text/)
    end

    it "requires a geohash rather than a point" do
      point = Data.define(:lat, :lon).new(37, -122)
      expect { format.encode(**values, location: point) }
        .to raise_error(IronLion::UUID::InvalidValueError, /location.*geohash/)
    end
  end
end
