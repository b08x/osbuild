# frozen_string_literal: true

require_relative "support/simplecov"

require "json"
require "tmpdir"
require "fileutils"

# The test process reads fixtures, progress files and subprocess output as
# UTF-8 whatever the locale. Subprocesses (the module, the CLI, the stub)
# keep the caller's locale; spec/locale_spec.rb runs them under LC_ALL=C.
Encoding.default_external = Encoding::UTF_8

ROOT = File.expand_path("..", __dir__)
$LOAD_PATH.unshift(File.join(ROOT, "gems/osbuild_progress/lib"))
$LOAD_PATH.unshift(File.join(ROOT, "lib"))
require "osbuild_progress"

require_relative "support/fixtures"
require_relative "support/encodings"

RSpec.configure do |config|
  config.expect_with(:rspec) { |c| c.syntax = :expect }
  config.disable_monkey_patching!
  config.order = :random
  config.include FixtureHelpers
  config.include EncodingHelpers
end
