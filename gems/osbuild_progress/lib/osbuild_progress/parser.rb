# frozen_string_literal: true

module OsbuildProgress
  # Turns image-builder `--progress verbose` lines into ProgressRecords.
  #
  # Unknown lines become `log` records; the parser never raises on input.
  # `total` stays nil: image-builder 85 prints no total stage count.
  class Parser
    PHASE_LINES = {
      "Manifest generation step" => "manifest",
      "Image building step" => "build",
      "manifest - finished successfully" => "export"
    }.freeze
    PIPELINE = /\APipeline (\S+): [0-9a-f]{64}\z/
    STAGE = /\A(org\.osbuild\.[a-z0-9_.-]+): [0-9a-f]{64} \{\z/
    DURATION = /\A⏱\s+Duration: ([0-9]+(?:\.[0-9]+)?)s\z/
    SUCCESS = /\AImage build successful: (.+)\z/

    attr_reader :stages, :image_candidate

    def initialize(cwd: Dir.pwd, clock: Clock.new)
      @cwd = File.expand_path(cwd)
      @clock = clock
      @context = { phase: nil, pipeline: nil, stage: nil, step: nil, total: nil }
      @stages = []
      @open_stage = nil
      @image_candidate = nil
    end

    # @parameter raw [String] one line of output, with or without its newline.
    # @returns [Hash | nil] the record for the line, nil for a blank line.
    def feed(raw)
      line = normalize(raw)
      return nil if line.strip.empty?

      event = classify(line)
      Record.build(event: event, elapsed_s: @clock.elapsed_s, context: @context, message: clean(line))
    end

    # @returns [Hash] the result record. A nil exit_code is derived from the output.
    def finish(exit_code: nil)
      path = image_path
      status = (exit_code.nil? || exit_code.zero?) && path ? "FINISHED" : "FAILED"
      exit_code = status == "FINISHED" ? 0 : 1 if exit_code.nil?
      Record.build(event: "result", elapsed_s: @clock.elapsed_s, context: @context)
            .merge("status" => status, "image_path" => path, "exit_code" => exit_code)
    end

    # The reported image path resolved against the build cwd, or nil when it
    # is missing or points outside the cwd.
    def image_path
      return nil unless @image_candidate

      path = File.expand_path(@image_candidate, @cwd)
      path.start_with?("#{@cwd}/") ? path : nil
    end

    # Restores parser state from records already written (the CLI --result mode).
    def restore(records)
      last = records.reject { |r| r["event"] == "result" }.last || {}
      @context = Record::CONTEXT.to_h { |key| [key, last.fetch(key.to_s, nil)] }
      records.each { |record| restore_candidate(record) }
      self
    end

    private

    def restore_candidate(record)
      return unless record["event"] == "log"

      match = SUCCESS.match(record["message"].to_s)
      @image_candidate = match[1] if match
    end

    def normalize(raw)
      raw.to_s.dup.force_encoding(Encoding::UTF_8).scrub("�").chomp
    end

    def clean(line)
      Redactor.call(line[0, Record::MAX_MESSAGE])[0, Record::MAX_MESSAGE]
    end

    def classify(line)
      return phase(line) if PHASE_LINES.key?(line)

      match_stage(line) || match_pipeline(line) || match_duration(line) || match_success(line) || "log"
    end

    def phase(line)
      @context[:phase] = PHASE_LINES.fetch(line)
      "phase"
    end

    def match_stage(line)
      match = STAGE.match(line) or return nil
      close_stage
      @context[:stage] = match[1]
      @context[:step] = @context[:step].to_i + 1
      @open_stage = { "pipeline" => @context[:pipeline], "stage" => match[1] }
      "stage"
    end

    def match_pipeline(line)
      match = PIPELINE.match(line) or return nil
      close_stage
      @context[:pipeline] = match[1]
      @context[:stage] = nil
      "log"
    end

    def match_duration(line)
      match = DURATION.match(line) or return nil
      @stages << @open_stage.merge("duration_s" => match[1].to_f) if @open_stage
      @open_stage = nil
      "log"
    end

    def match_success(line)
      match = SUCCESS.match(line) or return nil
      @image_candidate = match[1]
      "log"
    end

    def close_stage
      @open_stage = nil
    end
  end
end
