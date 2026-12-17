# frozen_string_literal: true

require "ironlion/uuid"
require "tmpdir"

Dir[File.join(__dir__, "support", "**", "*.rb")].each { require it }

# Classes the model field can resolve back to by name.
module Fixtures
  Order = Struct.new(:tenant_id, keyword_init: true)
  User = Struct.new(:tenant_id, keyword_init: true)
  Car = Struct.new(:model)

  class Invoice
    def self.iron_lion_model_id = 7
  end
end

module EnvHelpers
  def with_env(vars)
    saved = vars.keys.to_h { [it, ENV.fetch(it, nil)] }
    vars.each { |key, value| ENV[key] = value }
    yield
  ensure
    saved.each { |key, value| ENV[key] = value }
  end
end

RSpec.configure do |config|
  config.include EnvHelpers
  config.disable_monkey_patching!
  config.order = :random
  config.after { IronLion::UUID.reset! }
  config.around do |example|
    # Keep the developer's real environment from leaking into resolution.
    with_env(ENV.keys.grep(/\AIRON_LION_/).to_h { [it, nil] }) { example.run }
  end
end
