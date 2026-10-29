# frozen_string_literal: true

require "open3"

module OsbuildProgress
  # Runs a command from an argv array (no shell), feeds stdout and stderr
  # lines to a Parser, writes each record, and keeps the last lines of each.
  class Runner
    TAIL_LINES = 50

    attr_reader :tails

    def initialize(argv, parser:, writer:, chdir: Dir.pwd)
      @argv = argv
      @parser = parser
      @writer = writer
      @chdir = chdir
      @lock = Mutex.new
      @tails = { out: [], err: [] }
    end

    # @returns [Integer] the exit code (128 + signal when killed).
    def run
      Open3.popen3(*@argv, chdir: @chdir) do |stdin, out, err, wait|
        stdin.close
        [Thread.new { pump(out, @tails[:out]) }, Thread.new { pump(err, @tails[:err]) }].each(&:join)
        exit_code(wait.value)
      end
    end

    private

    def exit_code(status)
      status.exitstatus || (128 + status.termsig.to_i)
    end

    def pump(io, tail)
      io.binmode
      io.each_line(CLI::LINE_LIMIT) do |line|
        @lock.synchronize { take(line, tail) }
      end
    end

    def take(line, tail)
      tail << line.dup.force_encoding(Encoding::UTF_8).scrub("?").chomp
      tail.shift while tail.size > TAIL_LINES
      record = @parser.feed(line)
      @writer.write(record) if record
    end
  end
end
