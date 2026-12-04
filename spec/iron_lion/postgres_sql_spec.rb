# frozen_string_literal: true

require "open3"
require "rbconfig"

RSpec.describe "Postgres SQL generation" do
  it "embeds the UTC epoch in the same SQL regardless of local zone" do
    script = <<~RUBY
      require "iron_lion"
      format = IronLion.define { created_at bits: 40, epoch: "1969-05-01" }
      print IronLion::Postgres.new(format).install_sql
    RUBY
    sql = %w[UTC Australia/Brisbane America/Los_Angeles].map do |zone|
      output, error, status = Open3.capture3({ "TZ" => zone }, RbConfig.ruby, "-Ilib", "-e", script)
      raise error unless status.success?

      output
    end

    expect(sql.uniq.size).to eq(1)
    expect(sql.first).to include("- -21168000000, 40, 'created_at'")
  end
end
