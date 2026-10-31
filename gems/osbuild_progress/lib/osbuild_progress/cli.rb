# frozen_string_literal: true

require "optparse"

module OsbuildProgress
  # osbuild-progress-parse: the manual-build counterpart of the module.
  #
  #   image-builder build ... | osbuild-progress-parse --file F [--link L] [--defer-result]
  #   osbuild-progress-parse --file F --result CODE
  #   osbuild-progress-parse --poll-line F
  #   osbuild-progress-parse --watch F [--interval SECONDS] [--timeout SECONDS]
  class CLI
    USAGE = <<~TEXT
      Usage: osbuild-progress-parse --file PATH [--link PATH] [--cwd DIR] [--defer-result]
             osbuild-progress-parse --file PATH --result EXIT_CODE [--cwd DIR]
             osbuild-progress-parse --poll-line PATH
             osbuild-progress-parse --watch PATH [--interval SECONDS] [--timeout SECONDS]
    TEXT
    LINE_LIMIT = 1_048_576
    DEFAULT_INTERVAL = 1.0

    def initialize(argv, stdin: $stdin, stdout: $stdout, stderr: $stderr)
      @argv = argv.dup
      @stdin = stdin
      @stdout = stdout
      @stderr = stderr
      @options = { cwd: Dir.pwd }
    end

    # @returns [Integer] the process exit status.
    def run
      parse_options
      dispatch
    rescue Error, OptionParser::ParseError => e
      @stderr.puts("osbuild-progress-parse: #{e.message}")
      @stderr.puts(USAGE)
      2
    end

    private

    # Routes to the mode the options select, defaulting to the pass-through.
    def dispatch
      return poll_line if @options[:"poll-line"]
      return watch if @options[:watch]
      raise Error, "--file PATH is required" unless @options[:file]

      @options.key?(:result) ? append_result : pass_through
    end

    def parse_options
      parser = OptionParser.new
      flags = ["--file PATH", "--link PATH", "--cwd DIR", "--defer-result", "--poll-line PATH", "--watch PATH"]
      flags.each { |o| parser.on(o) }
      parser.on("--result CODE", Integer)
      parser.on("--interval SECONDS", Float)
      parser.on("--timeout SECONDS", Float)
      parser.parse!(@argv, into: @options)
    end

    def poll_line
      @stdout.puts(PollLine.for_file(@options[:"poll-line"]))
      0
    end

    def watch
      interval = positive_option(:interval, DEFAULT_INTERVAL)
      timeout = @options[:timeout] && positive_option(:timeout, nil)
      Watch.new(@options[:watch], interval: interval, timeout: timeout, stdout: @stdout).run
    end

    # @returns [Numeric] the value of +flag+ or +fallback+, raising unless positive.
    def positive_option(flag, fallback)
      seconds = @options.fetch(flag, fallback)
      raise Error, "--#{flag} SECONDS must be positive" unless seconds.positive?

      seconds
    end

    # A progress file that cannot be opened does not stop the pass-through:
    # the build upstream of the pipe keeps running, and the exit status says
    # the progress file is missing.
    def pass_through
      writer = open_writer
      parser = Parser.new(cwd: @options[:cwd])
      copy_lines(parser, writer)
      return 1 unless writer

      writer.write(parser.finish) unless @options[:"defer-result"]
      writer.close
      0
    end

    def open_writer
      Writer.open(@options[:file], link: @options[:link])
    rescue Error => e
      @stderr.puts("osbuild-progress-parse: #{e.message}; passing input through without a progress file")
      nil
    end

    def copy_lines(parser, writer)
      @stdin.binmode
      @stdout.binmode
      @stdin.each_line(LINE_LIMIT) do |line|
        @stdout.write(line)
        @stdout.flush
        record = parser.feed(line)
        writer.write(record) if writer && record
      end
    end

    def append_result
      records = read_records(@options[:file])
      offset = records.last&.fetch("elapsed_s", 0)
      parser = Parser.new(cwd: @options[:cwd], clock: Clock.new(offset: offset.is_a?(Integer) ? offset : 0))
      parser.restore(records)
      writer = Writer.open(@options[:file], create: false)
      writer.write(parser.finish(exit_code: @options[:result]))
      writer.close
      0
    end

    def read_records(path)
      raise Error, "#{path} is a symlink; refusing to read through it" if File.symlink?(path)

      File.foreach(path, mode: "rb").filter_map { |line| parse_record(line) }
    rescue SystemCallError => e
      raise Error, "cannot read #{path}: #{e.message}"
    end

    def parse_record(line)
      record = JSON.parse(line.force_encoding(Encoding::UTF_8).scrub("\uFFFD"))
      record if record.is_a?(Hash)
    rescue JSON::ParserError
      nil
    end
  end
end
