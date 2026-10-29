# frozen_string_literal: true

require_relative "lib/osbuild_progress/version"

Gem::Specification.new do |spec|
  spec.name = "osbuild_progress"
  spec.version = OsbuildProgress::VERSION
  spec.authors = ["Robert Pannick"]
  spec.summary = "Parse image-builder --progress verbose output into JSON Lines progress records"
  spec.description = "Parser, JSON Lines writer and the osbuild-progress-parse CLI for image-builder builds."
  spec.license = "MIT"
  spec.required_ruby_version = ">= 3.3"
  spec.metadata["rubygems_mfa_required"] = "true"

  spec.files = Dir["lib/**/*.rb", "exe/*"]
  spec.bindir = "exe"
  spec.executables = ["osbuild-progress-parse"]
  spec.require_paths = ["lib"]
end
