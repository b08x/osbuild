# frozen_string_literal: true

module OsbuildProgress
  # Builds the one-line status that build_poll.yml prints on every poll, and
  # the inline line the --watch poller redraws in place.
  module PollLine
    WAITING = "[build] waiting for progress file"
    UNREADABLE = "[build] unreadable progress record"
    TAIL_BYTES = 65_536
    CONTROL = /[\x00-\x1f\x7f]/
    BAR_WIDTH = 20
    SPINNERS = ["⠋", "⠙", "⠹", "⠸", "⠼", "⠴", "⠦", "⠧", "⠇", "⠏"].freeze

    module_function

    # @returns [String] the poll line for the last complete record in +path+.
    def for_file(path)
      line = last_complete_line(path)
      return WAITING unless line

      record = record_for(line)
      record ? for_record(record) : UNREADABLE
    end

    def for_record(record)
      return result_line(record) if record["event"] == "result"

      elapsed = Record.format_elapsed(record["elapsed_s"])
      return "[build] phase #{text(record['phase'] || 'starting')} · #{elapsed}" unless record["stage"]

      "[build] pipeline #{text(record['pipeline'])} · stage #{step(record)} #{text(record['stage'])} · #{elapsed}"
    end

    # @returns [String] the line the inline poller redraws for +record+.
    def inline_for_record(record, spinner_idx: 0)
      return result_line(record) if record["event"] == "result"

      elapsed = Record.format_elapsed(record["elapsed_s"])
      return inline_stage_line(record, elapsed, spinner_idx) if record["stage"]

      "[build] [#{spinner(spinner_idx)}] · phase #{text(record['phase'] || 'starting')} · #{elapsed}"
    end

    # @returns [String] the line the inline poller redraws for +path+; a
    #   waiting line while the newest complete record is absent or unreadable.
    def inline_for_file(path, spinner_idx: 0)
      record = record_for(last_complete_line(path))
      return inline_waiting(spinner_idx: spinner_idx) unless record

      inline_for_record(record, spinner_idx: spinner_idx)
    end

    def inline_waiting(spinner_idx: 0)
      "[build] [#{spinner(spinner_idx)}] waiting for progress file"
    end

    def progress_bar(step, total, width: BAR_WIDTH)
      step = step.to_i
      total = total.to_i
      "[#{bar(scaled(step, total, width), width)}] #{scaled(step, total, 100)}%"
    end

    def spinner(idx)
      SPINNERS[idx % SPINNERS.size]
    end

    # @returns [Hash, nil] the record parsed from +line+, or nil when +line+
    #   is nil, unparseable, or not a JSON object.
    def record_for(line)
      return nil unless line

      record = JSON.parse(line)
      record.is_a?(Hash) ? record : nil
    rescue JSON::ParserError, EncodingError
      nil
    end

    def inline_stage_line(record, elapsed, spinner_idx)
      if record["step"] && record["total"]
        return "[build] #{progress_bar(record['step'], record['total'])} · pipeline #{text(record['pipeline'])} · " \
               "stage #{step(record)} #{text(record['stage'])} · #{elapsed}"
      end

      "[build] [#{spinner(spinner_idx)}] · pipeline #{text(record['pipeline'])} · " \
        "stage #{step(record)} #{text(record['stage'])} · #{elapsed}"
    end

    def result_line(record)
      elapsed = Record.format_elapsed(record["elapsed_s"])
      "[build] #{text(record['status'])} exit #{text(record['exit_code'])} · #{elapsed}"
    end

    # @returns [Integer] +step+ scaled onto +scale+ (0..scale), 0 when +total+
    #   is unusable.
    def scaled(step, total, scale)
      total.positive? ? (step * scale / total).clamp(0, scale) : 0
    end

    def bar(filled, width)
      "#{'█' * filled}#{'░' * (width - filled)}"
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

      complete_lines(path).reverse.find { |l| !l.strip.empty? }&.force_encoding(Encoding::UTF_8)
    end

    # @returns [Array<String>] the complete (newline-terminated) lines of the
    #   last TAIL_BYTES of +path+.
    def complete_lines(path)
      data = tail_bytes(path)
      data[0, (data.rindex("\n") || -1) + 1].split("\n")
    end

    def tail_bytes(path)
      File.open(path, "rb") do |io|
        io.seek([io.size - TAIL_BYTES, 0].max)
        io.read
      end
    end
  end
end
