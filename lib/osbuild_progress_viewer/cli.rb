# frozen_string_literal: true

require "optparse"
require "osbuild_progress"
require_relative "inventory"
require_relative "sanitizer"
require_relative "messages"
require_relative "sources"
require_relative "panel"
require_relative "model"

module OsbuildProgressViewer
  # bin/osbuild-progress [HOST] [--file PATH] [--exit-on-done]
  class CLI
    BANNER = <<~TEXT
      Usage: osbuild-progress [HOST] [--file PATH] [--exit-on-done] [--inventory PATH]

        HOST                 one host of the inventory group builder (default: all)
    TEXT
    DEFAULT_INVENTORY = File.expand_path("../../inventory/hosts.yml", __dir__)

    def initialize(argv, stdout: $stdout, stderr: $stderr)
      @argv = argv.dup
      @stdout = stdout
      @stderr = stderr
      @options = { inventory: DEFAULT_INVENTORY, exit_on_done: false }
    end

    # @returns [Integer] the process exit status.
    def run
      parser.parse!(@argv)
      return 0 if @options[:help]

      model = build_model
      run_tui(model)
      0
    rescue OptionParser::ParseError, Error => e
      @stderr.puts("osbuild-progress: #{e.message}")
      2
    end

    private

    def parser
      OptionParser.new do |opts|
        opts.banner = BANNER
        opts.on("--file PATH", "progress file to follow on every host") { |v| @options[:file] = v }
        opts.on("--exit-on-done", "quit once every panel shows a result") { @options[:exit_on_done] = true }
        opts.on("--inventory PATH", "YAML inventory (default: inventory/hosts.yml)") { |v| @options[:inventory] = v }
        opts.on("-h", "--help", "show this help") { @options[:help] = @stdout.puts(opts.help) || true }
      end
    end

    def build_model
      inventory = Inventory.load(@options[:inventory])
      host = @argv.first
      if host && !inventory.fetch(host)
        raise Error, "unknown host #{host.inspect}; hosts in group builder: #{inventory.names.join(', ')}"
      end

      Model.build(inventory: inventory, host: host, file: @options[:file], exit_on_done: @options[:exit_on_done])
    end

    def run_tui(model)
      model.start
      Bubbletea.run(model, alt_screen: true)
    ensure
      model&.stop
    end
  end
end
