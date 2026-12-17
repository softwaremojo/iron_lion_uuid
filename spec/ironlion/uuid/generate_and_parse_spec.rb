# frozen_string_literal: true

RSpec.describe "Generating and parsing" do
  before do
    IronLion::UUID.configure do
      tenant   bits: 20
      model    bits: 10
      node     bits: 10
      sequence bits: 12
    end
  end

  let(:id) { IronLion::UUID.generate(Fixtures::Order.new(tenant_id: 4211), node: 53) }

  it "round-trips every field through the string form" do
    parsed = IronLion::UUID.parse(id.to_s)
    expect(parsed).to eq(id)
    expect(parsed.to_h).to eq(id.to_h)
    expect(parsed.tenant).to eq(4211)
    expect(parsed.node).to eq(53)
    expect(parsed.model).to eq(Fixtures::Order)
  end

  it "records creation time to the millisecond, in UTC" do
    before = Time.now
    created = IronLion::UUID.generate(tenant: 1, model: "X", node: 1).created_at
    expect(created).to be_utc
    expect(created).to be_between(Time.at(before.to_i), Time.now)
  end

  it "sorts in creation order" do
    ids = Array.new(2000) { IronLion::UUID.generate(tenant: 1, model: "X", node: 1) }
    expect(ids.sort).to eq(ids)
    expect(ids.map(&:to_s).sort).to eq(ids.map(&:to_s))
  end

  it "holds counterless timestamps until wall time catches up" do
    format = IronLion::UUID.define { random bits: 74 }
    wall = [1000, 1000, 900, 950, 1000, 1001]
    format.clock.source = -> { wall.shift }

    times = Array.new(wall.size) { format.generate.created_at }
    held_time = Time.utc(1970, 1, 1, 0, 0, 1)
    resumed_time = Time.utc(1970, 1, 1, 0, 0, 1.001r)

    expect(times).to eq(([held_time] * 5) + [resumed_time])
  end

  it "holds a counterless timestamp even before the Unix epoch" do
    format = IronLion::UUID.define { created_at time: 48, epoch: "1960-01-01" }
    wall = [-1000, -2000]
    format.clock.source = -> { wall.shift }

    times = Array.new(wall.size) { format.generate.created_at }

    expect(times).to eq([Time.utc(1969, 12, 31, 23, 59, 59)] * 2)
  end

  it "keeps a counterless format's hold separate from explicit times and other formats" do
    format = IronLion::UUID.define { random bits: 74 }
    other = IronLion::UUID.define { random bits: 74 }
    wall = 1000
    source = -> { wall }
    format.clock.source = source
    other.clock.source = source
    first = format.generate
    wall = 900

    backdated = format.generate(created_at: 800)
    future = format.generate(created_at: 1100)

    expect(backdated.created_at).to eq(Time.utc(1970, 1, 1, 0, 0, 0.8r))
    expect(future.created_at).to eq(Time.utc(1970, 1, 1, 0, 0, 1.1r))
    expect(format.generate.created_at).to eq(first.created_at)
    expect(other.generate.created_at).to eq(Time.utc(1970, 1, 1, 0, 0, 0.9r))
    expect(format.clock.now).to eq(900)
  end

  it "recovers after a counterless mint exceeds the time field" do
    format = IronLion::UUID.define { created_at time: 2 }
    wall = 1
    format.clock.source = -> { wall }
    format.generate
    wall = 4

    expect { format.generate }.to raise_error(IronLion::UUID::OverflowError)

    wall = 2
    expect(format.generate.created_at).to eq(Time.utc(1970, 1, 1, 0, 0, 0.002r))
  end

  it "does not hold a timestamp from a failed counterless value resolution" do
    format = IronLion::UUID.define { tenant bits: 20 }
    wall = 1000
    format.clock.source = -> { wall }
    format.generate(tenant: 1)
    wall = 2000

    expect { format.generate }.to raise_error(IronLion::UUID::MissingValueError)

    wall = 1500
    expect(format.generate(tenant: 1).created_at).to eq(Time.utc(1970, 1, 1, 0, 0, 1.5r))
  end

  it "lets a counterless resolver mint another ID on the same format" do
    format = nil
    nested = nil
    resolver = lambda {
      nested = format.generate(tenant: 2)
      1
    }
    format = IronLion::UUID.define { tenant bits: 20, from: resolver }
    wall = [1000, 900]
    format.clock.source = -> { wall.shift }

    outer = format.generate

    expect([nested.tenant, outer.tenant]).to eq([2, 1])
    expect(outer.created_at).to eq(nested.created_at)
  end

  it "orders the sequence but not the UUID when a preceding field decreases" do
    format = IronLion::UUID.define do
      tenant bits: 20
      sequence bits: 12
    end
    format.clock.source = -> { 1000 }

    first = format.generate(tenant: 2)
    second = format.generate(tenant: 1)

    expect(second.created_at).to eq(first.created_at)
    expect([first.sequence, second.sequence]).to eq([0, 1])
    expect(second.to_i).to be < first.to_i
  end

  it "backdates with an explicit created_at" do
    past = Time.utc(2020, 2, 29, 12, 0, 0.25r)
    id = IronLion::UUID.generate(tenant: 1, model: "X", node: 1, created_at: past)

    expect(id.created_at).to eq(past)
  end

  it "parses ids, integers and pasted strings alike" do
    expect(IronLion::UUID.parse(id)).to eq(id)
    expect(IronLion::UUID.parse(id.to_i)).to eq(id)
    expect(IronLion::UUID.parse(" #{id.to_s.upcase} ")).to eq(id)
  end

  it "decodes with another format when told to" do
    other = IronLion::UUID.define { shard bits: 74 }
    reread = IronLion::UUID.parse(id.to_s, format: other)
    expect(reread.created_at).to eq(id.created_at)
    expect(reread).to respond_to(:shard)
    expect(reread).not_to respond_to(:tenant)
  end

  describe "the id" do
    it "reads fields by method or by name" do
      expect(id[:tenant]).to eq(id.tenant)
      expect(id["node"]).to eq(53)
      expect { id[:nope] }.to raise_error(IronLion::UUID::UnknownFieldError, /no nope field/)
    end

    it "is a string where a string is expected" do
      expect("id: " + id).to eq("id: #{id}") # rubocop:disable Style/StringConcatenation
      expect(id.to_s).to match(/\A\h{8}-\h{4}-8\h{3}-[89ab]\h{3}-\h{12}\z/)
    end

    it "inspects as the facts a developer wants" do
      timestamp = /\d{4}-\d\d-\d\d \d\d:\d\d:\d\d\.\d{3} UTC/
      expect(id.inspect).to match(
        /\A#<IronLion::UUID::Id #{id} created_at=#{timestamp} tenant=4211 model=Fixtures::Order node=53 sequence=\d+>\z/
      )
    end

    it "is a frozen value object" do
      expect(id).to be_frozen
      expect({ id => 1 }[IronLion::UUID.parse(id.to_s)]).to eq(1)
    end
  end

  describe "mistakes" do
    it "rejects unknown fields, suggesting the field meant" do
      expect { IronLion::UUID.generate(tenat: 1) }
        .to raise_error(
          IronLion::UUID::UnknownFieldError,
          /unknown field :tenat; .*\. Did you mean tenant\?\z/
        )
    end

    it "suggests nothing when no field is close" do
      expect { IronLion::UUID.generate(colour: 1) }
        .to raise_error(
          IronLion::UUID::UnknownFieldError,
          /unknown field :colour; this format has [a-z_, ]+\z/
        )
    end

    it "suggests the field meant when reading an unknown one" do
      expect { id[:tenat] }
        .to raise_error(
          IronLion::UUID::UnknownFieldError,
          /no tenat field \(it has .*\)\. Did you mean tenant\?\z/
        )
    end

    it "suggests nothing when reading a field nothing is close to" do
      expect { id[:colour] }.to raise_error(
        IronLion::UUID::UnknownFieldError, /no colour field \(it has [a-z_, ]+\)\z/
      )
    end

    it "rejects values for generated fields" do
      expect { IronLion::UUID.generate(tenant: 1, model: "X", node: 1, sequence: 3) }
        .to raise_error(IronLion::UUID::InvalidValueError, /sequence is generated/)
    end

    it "raises errors that rescue IronLion::UUID::Error catches" do
      expect(IronLion::UUID::UnknownFieldError).to be < IronLion::UUID::Error
      expect(IronLion::UUID::InvalidValueError).to be < IronLion::UUID::Error
    end

    it "rejects values too wide for their field" do
      expect { IronLion::UUID.generate(tenant: 1 << 20, model: "X", node: 1) }
        .to raise_error(IronLion::UUID::OverflowError, /tenant 1048576 does not fit in 20 bits/)
    end

    it "accepts the last millisecond and explains the first overflowing millisecond" do
      IronLion::UUID.configure { created_at time: 40, epoch: "1969-05-01T00:00:00Z" }
      last = Time.utc(2004, 3, 3, 19, 53, Rational(47_775, 1000))
      overflow = Time.utc(2004, 3, 3, 19, 53, Rational(47_776, 1000))

      expect(IronLion::UUID.generate(created_at: last).created_at).to eq(last)
      expect { IronLion::UUID.generate(created_at: overflow) }.to raise_error(
        IronLion::UUID::OverflowError,
        "2004-03-03 19:53:47.776 UTC is outside the 40-bit range of created_at " \
        "(last instant 2004-03-03 19:53:47.775 UTC)"
      )
    end

    it "accepts the first millisecond and explains an instant before a different epoch" do
      IronLion::UUID.configure { created_at time: 12, epoch: "2026-01-01T00:00:00Z" }
      first = Time.utc(2026, 1, 1)
      underflow = Time.utc(2025, 12, 31, 23, 59, Rational(59_999, 1000))

      expect(IronLion::UUID.generate(created_at: first).created_at).to eq(first)
      expect { IronLion::UUID.generate(created_at: underflow) }.to raise_error(
        IronLion::UUID::OverflowError,
        "2025-12-31 23:59:59.999 UTC is outside the 12-bit range of created_at " \
        "(first instant 2026-01-01 00:00:00.000 UTC)"
      )
    end
  end

  it "explains when it has not been configured" do
    IronLion::UUID.reset!

    expect { IronLion::UUID.generate }
      .to raise_error(IronLion::UUID::NotConfiguredError, /IronLion::UUID.configure/)
  end
end
