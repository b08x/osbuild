# frozen_string_literal: true

require "json"
require "time"

require_relative "osbuild_progress/version"
require_relative "osbuild_progress/record"
require_relative "osbuild_progress/redactor"
require_relative "osbuild_progress/clock"
require_relative "osbuild_progress/parser"
require_relative "osbuild_progress/writer"
require_relative "osbuild_progress/runner"
require_relative "osbuild_progress/poll_line"
require_relative "osbuild_progress/watch"
require_relative "osbuild_progress/cli"

# Parses image-builder `--progress verbose` output into ProgressRecords and
# writes them as JSON Lines. Standard library only.
module OsbuildProgress
  # Raised for any condition the caller must handle (unwritable progress file,
  # symlinked paths, bad CLI input).
  class Error < StandardError; end
end
