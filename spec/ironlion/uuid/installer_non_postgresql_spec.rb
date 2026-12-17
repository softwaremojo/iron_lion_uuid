# frozen_string_literal: true

RSpec.describe IronLion::UUID::Installer do
  it "does nothing on databases other than PostgreSQL" do
    sqlite = Data.define(:adapter_name).new("SQLite")
    format = IronLion::UUID.define { tenant bits: 4 }
    installer = described_class.new(sqlite, format:)

    report = installer.call
    expect(report.installed).to be_empty
    expect(report.skipped).to be_empty
    expect { installer.uninstall }.not_to raise_error
  end
end
