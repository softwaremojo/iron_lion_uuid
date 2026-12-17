# frozen_string_literal: true

RSpec.describe IronLion::UUID::ModelTable, ".default" do
  after do
    described_class.default_path = nil
    described_class.default_assign = nil
  end

  it "keeps tables in memory and assigning unless told otherwise" do
    table = IronLion::UUID.define { model bits: 8 }.fields[1].behavior.table
    expect(table.path).to be_nil
    expect(table).to be_assign
  end

  it "uses the configured default path and assignment, as the Railtie sets them" do
    described_class.default_path = "config/iron_lion.yml"
    described_class.default_assign = false

    implied = IronLion::UUID.define { model bits: 8 }.fields[1].behavior.table
    named_format = IronLion::UUID.define { model bits: 8, table: "elsewhere.yml" }
    named = named_format.fields[1].behavior.table

    expect([implied.path, implied.assign?]).to eq(["config/iron_lion.yml", false])
    expect([named.path, named.assign?]).to eq(["elsewhere.yml", false])
  end
end
