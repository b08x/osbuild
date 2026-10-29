# frozen_string_literal: true

module OsbuildProgress
  # Whole seconds since a start point, from the monotonic clock.
  class Clock
    def initialize(offset: 0)
      @offset = offset
      @start = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    end

    def elapsed_s
      @offset + (Process.clock_gettime(Process::CLOCK_MONOTONIC) - @start).floor
    end

    def elapsed_f
      @offset + (Process.clock_gettime(Process::CLOCK_MONOTONIC) - @start)
    end
  end
end
