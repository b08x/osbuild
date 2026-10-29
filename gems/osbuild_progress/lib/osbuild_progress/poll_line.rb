# frozen_string_literal: true

module OsbuildProgress
  # Builds the one-line status that build_poll.yml prints on every poll.
  module PollLine
    WAITING = "[build] waiting for progress file"
    UNREADABLE = "[build] unreadable progress record"
    TAIL_BYTES = 65_536
    CONTROL = /[\x00-\x1f\x7f]/

    module_function

    # @returns [String] the poll line for the last complete record in +path+.
    def for_file(path)
      line = last_complete_line(path)
      return WAITING if line.nil?

      record = JSON.parse(line)
      record.is_a?(Hash) ? for_record(record) : UNREADABLE
    rescue JSON::ParserError, EncodingError
      UNREADABLE
    end

    def for_record(record)
      elapsed = Record.format_elapsed(record["elapsed_s"])
      if record["event"] == "result"
        return "[build] #{text(record['status'])} exit #{text(record['exit_code'])} · #{elapsed}"
      end
      return "[build] phase #{text(record['phase'] || 'starting')} · #{elapsed}" unless record["stage"]

      "[build] pipeline #{text(record['pipeline'])} · stage #{step(record)} #{text(record['stage'])} · #{elapsed}"
    end

    def step(record)
      total = record["total"]
      total.nil? ? text(record["step"]) : "#{text(record['step'])}/#{text(total)}"
    end

    def text(value)
      value.to_s.dup.force_encoding(Encoding::UTF_8).scrub("?").gsub(CONTROL, "")
    end

    def last_complete_line(path)
      return nil unless File.file?(path)

      data = tail_bytes(path)
      complete = data[0, (data.rindex("\n") || -1) + 1]
      complete.split("\n").reverse.find { |l| !l.strip.empty? }&.force_encoding(Encoding::UTF_8)
    end

    def tail_bytes(path)
      File.open(path, "rb") do |io|
        io.seek([io.size - TAIL_BYTES, 0].max)
        io.read
      end
    end
  end
end
