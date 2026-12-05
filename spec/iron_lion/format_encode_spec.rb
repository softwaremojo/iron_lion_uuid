# frozen_string_literal: true

RSpec.describe IronLion::Format, "#encode" do
  let(:table) { IronLion::ModelTable.new }
  let(:format) do
    model_table = table
    IronLion.define do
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
          .to raise_error(IronLion::MissingValueError, /\b#{field}\b/)
      end
    end
  end

  it "rejects unknown fields" do
    expect { format.encode(**values, tyop: 1) }
      .to raise_error(IronLion::UnknownFieldError, /tyop/)
  end

  invalid_types = ["1", 1.0, nil]
  out_of_range = [-1, 4]

  %i[sequence random].each do |field|
    invalid_types.each do |invalid|
      it "rejects #{invalid.inspect} as a value for #{field}" do
        expect { format.encode(**values, field => invalid) }
          .to raise_error(IronLion::InvalidValueError, /#{field}.*integer/)
      end
    end

    out_of_range.each do |outside|
      it "rejects #{field} outside its bit range (#{outside})" do
        expect { format.encode(**values, field => outside) }
          .to raise_error(IronLion::OverflowError, /#{field}.*0\.\.3/)
      end
    end

    it "still disallows #{field} when minting" do
      expect { format.generate(tenant: 3, node: 5, model: 7, **{ field => 1 }) }
        .to raise_error(IronLion::InvalidValueError, /#{field} is generated/)
    end
  end

  it "requires a resolved model number without assigning one" do
    expect { format.encode(**values, model: "Shop::Order") }
      .to raise_error(IronLion::InvalidValueError, /model number/)
    expect(table.to_h).to be_empty
  end

  it "requires even the implicit trailing random field" do
    implicit = IronLion.define { tenant bits: 4 }
    expect { implicit.encode(created_at: 12_345, tenant: 3) }
      .to raise_error(IronLion::MissingValueError, /random/)
  end
end
