# frozen_string_literal: true

require "bubbles"
require "lipgloss"
require "osbuild_progress"

module OsbuildProgressViewer
  # One host's build state, updated from ProgressRecords, rendered as text.
  class Panel
    LOG_LINES = 5
    LOG_WIDTH = 160
    BAR_WIDTH = 40
    BANNERS = {
      "FINISHED" => "\e[1;30;42m",
      "FAILED" => "\e[1;97;41m"
    }.freeze
    RESET = "\e[0m"

    attr_reader :name, :logs, :result, :error

    def initialize(name)
      @name = name
      @header = nil
      @record = nil
      @logs = []
      @result = nil
      @error = nil
      @waiting = nil
      @frame = 0
      @bar = Bubbles::Progress.new(width: BAR_WIDTH)
    end

    def done?
      !@result.nil?
    end

    # A header record starts a new build (a retry or a rebuild behind the
    # same current.progress.jsonl), so it clears the previous build's state.
    def apply(record)
      @waiting = nil
      @error = nil
      header = OsbuildProgress::Record.parse_header(record["message"])
      header ? start_build(header) : remember_log(record)
      @record = record
      @result = record if record["event"] == "result"
    end

    def fail(text)
      @error = Sanitizer.call(text)
    end

    def wait_for(path)
      @waiting = Sanitizer.call(path)
    end

    def tick
      @frame += 1
    end

    def view
      Lipgloss::Style.new.border(Lipgloss::ROUNDED_BORDER).padding(0, 1).render(body.join("\n"))
    end

    private

    def start_build(header)
      @header = header
      @logs = []
      @result = nil
    end

    def remember_log(record)
      return unless record["event"] == "log"

      @logs << Sanitizer.call(record["message"])[0, LOG_WIDTH]
      @logs.shift while @logs.size > LOG_LINES
    end

    def body
      [title, *state_lines, *@logs.map { |line| "  #{line}" }, banner].compact
    end

    def title
      parts = @header ? [@header[:blueprint], @header[:distro], @header[:image_type]].map { |v| Sanitizer.call(v) } : []
      [@name, *parts].join(" · ")
    end

    def state_lines
      return ["error: #{@error}"] if @error
      return ["waiting for #{@waiting}"] if @waiting
      return ["waiting for the first record"] unless @record

      ["phase: #{field('phase') || '-'}", stage_line, progress_line, "elapsed: #{elapsed}"].compact
    end

    def stage_line
      return nil unless field("stage")

      spinner = done? ? " " : frames[@frame % frames.size]
      "stage: #{spinner} #{field('pipeline')} · #{field('stage')}"
    end

    def progress_line
      step = @record["step"]
      return nil unless step.is_a?(Integer)

      total = @record["total"]
      return "step #{step}/#{total} #{@bar.view_as(step.fdiv(total))}" if total.is_a?(Integer) && total.positive?

      "step #{step} #{indeterminate_bar}"
    end

    def indeterminate_bar
      width = BAR_WIDTH - 5
      position = @frame % width
      ("░" * width).tap { |bar| bar[position] = "█" }
    end

    def elapsed
      OsbuildProgress::Record.format_elapsed(@record["elapsed_s"])
    end

    def banner
      return nil unless @result

      status = @result["status"].to_s
      colour = BANNERS.fetch(status, BANNERS["FAILED"])
      "#{colour} #{Sanitizer.call(status)} exit #{@result['exit_code']} #{RESET}"
    end

    def field(key)
      value = @record[key]
      value.nil? ? nil : Sanitizer.call(value)
    end

    def frames
      Bubbles::Spinners::DEFAULT[:frames]
    end
  end
end
