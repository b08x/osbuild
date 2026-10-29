# frozen_string_literal: true

require "optparse"

module OsbuildProgress
  # osbuild-progress-parse: the manual-build counterpart of the module.
  #
  #   image-builder build ... | osbuild-progress-parse --file F [--link L] [--defer-result]
  #   osbuild-progress-parse --file F --result CODE
  #   osbuild-progress-parse --poll-line F
  class CLI
    USAGE = <<~TEXT
      Usage: osbuild-progress-parse --file PATH [--link PATH] [--cwd DIR] [--defer-result]
             osbuild-progress-parse --file PATH --result EXIT_CODE [--cwd DIR]
             osbuild-progress-parse --poll-line PATH
    TEXT
    LINE_LIMIT = 1_048_576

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
      return poll_line if @options[:"poll-line"]
      raise Error, "--file PATH is required" unless @options[:file]

      @options.key?(:result) ? append_result : pass_through
    rescue Error, OptionParser::ParseError => e
      @stderr.puts("osbuild-progress-parse: #{e.message}")
      @stderr.puts(USAGE)
      2
    end

    private

    def parse_options
      parser = OptionParser.new
      ["--file PATH", "--link PATH", "--cwd DIR", "--defer-result", "--poll-line PATH"].each { |o| parser.on(o) }
      parser.on("--result CODE", Integer)
      parser.parse!(@argv, into: @options)
    end

    def poll_line
      @stdout.puts(PollLine.for_file(@options[:"poll-line"]))
      0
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
