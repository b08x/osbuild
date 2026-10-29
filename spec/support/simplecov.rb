# frozen_string_literal: true

# Line coverage for the project-owned production Ruby.
#
# Loaded first by spec_helper.rb, and preloaded through RUBYOPT into every Ruby
# subprocess a spec starts (the osbuild_image_build module runs as a WANT_JSON
# script), so each process stores its own result in coverage/.resultset.json
# and SimpleCov merges them. Nothing is printed: `rspec --format json` output
# and the module's stdout must stay parseable.
return if ENV["MUTANT"] # mutant forks per mutation; keep its runs out of the coverage data.

require "simplecov"

# Writes no report; SimpleCov.result already stored coverage/.resultset.json.
class SilentCoverageFormatter
  def format(_result) = nil
end

root = File.expand_path("../..", __dir__)
SimpleCov.root(root)
SimpleCov.command_name("rspec-#{Process.pid}") unless $PROGRAM_NAME.end_with?("rspec")
SimpleCov.formatter = SilentCoverageFormatter
SimpleCov.print_error_status = false
SimpleCov.start do
  add_filter %r{\A/(?!gems/osbuild_progress/(lib|exe)/|lib/osbuild_progress_viewer/|roles/osbuild/library/|bin/)}
  track_files "{gems/osbuild_progress/lib/**/*.rb,lib/osbuild_progress_viewer/**/*.rb}"
end

preload = "-r#{__FILE__}"
ENV["RUBYOPT"] = [ENV.fetch("RUBYOPT", nil), preload].compact.join(" ") unless ENV["RUBYOPT"].to_s.include?(preload)
