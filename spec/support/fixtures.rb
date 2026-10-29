# frozen_string_literal: true

# Helpers for the captured image-builder fixtures.
module FixtureHelpers
  FIXTURE_DIR = File.join(ROOT, "spec/fixtures/image_builder")
  PREFIX = 30

  def fixture_path(name)
    File.join(FIXTURE_DIR, name)
  end

  # Fixture lines with the capture timestamp prefix removed.
  def fixture_lines(name)
    File.readlines(fixture_path(name), chomp: true).map { |line| line[PREFIX..] || "" }
  end

  def fixture_exit(name)
    Integer(File.read(fixture_path(name.sub(".log", ".exit"))).strip)
  end
end
