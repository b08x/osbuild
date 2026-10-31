# frozen_string_literal: true

module OsbuildProgress
  # The inline progress poller behind the CLI's --watch mode: one tick per
  # interval, redrawing the newest progress record in place on a TTY, one
  # clean line per change anywhere else.
  class Watch
    TIMEOUT_EXIT = 124

    def initialize(path, interval:, timeout:, stdout:)
      @path = path
      @interval = interval
      @stdout = stdout
      @deadline = timeout && (clock + timeout)
      @tick = 0
    end

    # @returns [Integer] the result record's exit code, or 124 after +timeout+.
    def run
      loop do
        record = read_record
        return finish(record) if result?(record)
        return timed_out if expired?

        @shown = redraw(line_for(record))
        @tick += 1
      end
    end

    private

    def result?(record)
      record && record["event"] == "result"
    end

    def expired?
      @deadline && clock >= @deadline
    end

    # Draws +line+ when it changed on this tick, then waits one interval
    # (never past the deadline).
    def redraw(line)
      write_frame(line) if @stdout.tty? || line != @shown
      sleep([@interval, @deadline ? @deadline - clock : nil].compact.min)
      line
    end

    def line_for(record)
      return PollLine.inline_waiting(spinner_idx: @tick) unless record

      PollLine.inline_for_record(record, spinner_idx: @tick)
    end

    def finish(record)
      write_frame(PollLine.inline_for_record(record, spinner_idx: @tick), newline: true)
      record["exit_code"].to_i
    end

    def timed_out
      @stdout.write("[build] timed out\n")
      @stdout.flush
      TIMEOUT_EXIT
    end

    # A TTY redraws in place; anything else gets one clean line per change.
    def write_frame(line, newline: false)
      frame = @stdout.tty? ? "\r#{line}\e[K#{"\n" if newline}" : "#{line}\n"
      @stdout.write(frame)
      @stdout.flush
    end

    def read_record
      PollLine.record_for(PollLine.last_complete_line(@path))
    end

    def clock
      Process.clock_gettime(Process::CLOCK_MONOTONIC)
    end
  end
end
