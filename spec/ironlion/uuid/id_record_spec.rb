# frozen_string_literal: true

RSpec.describe IronLion::UUID::Id, "#record" do
  let(:format) { IronLion::UUID.define { model bits: 8 } }

  it "asks the model class to find the id" do
    model = Class.new { def self.find(id) = [:found, id] }
    stub_const("Fixtures::Ticket", model)
    id = format.generate(model: Fixtures::Ticket)
    expect(id.record).to eq([:found, id.to_s])
  end

  it "explains when the format has no model field" do
    id = IronLion::UUID.define { tenant bits: 8 }.generate(tenant: 1)
    expect { id.record }.to raise_error(IronLion::UUID::Error, /no model field/)
  end

  it "does not treat a text field named model as a model reference" do
    text_format = IronLion::UUID.define { model chars: 4 }
    uuid = text_format.generate(model: "ab12").to_s

    expect(IronLion::UUID.parse(uuid, format: text_format).model).to eq("ab12")
    expect { IronLion::UUID.find(uuid, format: text_format) }.to raise_error(
      IronLion::UUID::Error,
      "this format has no model field, so an id cannot say which record it names"
    )
  end

  it "explains when the model is not a loaded class" do
    id = format.generate(model: "Archived::Thing")
    expect { id.record }.to raise_error(
      IronLion::UUID::Error, /names model "Archived::Thing", which is not a loaded class/
    )
  end

  it "is available from a bare id through IronLion::UUID.find" do
    stub_const("Fixtures::Ticket", Class.new { def self.find(id) = id })
    IronLion::UUID.configure { model bits: 8 }
    id = IronLion::UUID.generate(model: Fixtures::Ticket)
    expect(IronLion::UUID.find(id.to_s.upcase)).to eq(id.to_s)
  end
end
