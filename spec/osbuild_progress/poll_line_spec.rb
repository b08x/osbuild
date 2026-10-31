# frozen_string_literal: true

RSpec.describe OsbuildProgress::PollLine do
  around do |example|
    Dir.mktmpdir("poll-line-spec") do |dir|
      @dir = dir
      example.run
    end
  end

  let(:file) { File.join(@dir, "a.progress.jsonl") }

  def poll(content)
    File.binwrite(file, content)
    described_class.for_file(file)
  end

  def line(record) = "#{JSON.generate(record)}\n"

  let(:stage) do
    { "event" => "stage", "phase" => "build", "pipeline" => "os", "stage" => "org.osbuild.rpm", "step" => 12,
      "total" => 40, "elapsed_s" => 312 }
  end

  describe "file handling" do
    it "reports waiting when the file is missing or a directory" do
      expect(described_class.for_file(file)).to eq("[build] waiting for progress file")
      expect(described_class.for_file(@dir)).to eq("[build] waiting for progress file")
    end

    it "reports waiting while the file holds only a partial line or blank lines" do
      expect(poll(%({"event":"phase","phase":"build","elapsed_s":1}))).to eq("[build] waiting for progress file")
      expect(poll("")).to eq("[build] waiting for progress file")
      expect(poll("\n  \n\n")).to eq("[build] waiting for progress file")
    end

    it "uses the last complete non-blank line" do
      content = [line(stage.merge("stage" => "org.osbuild.first")), line(stage), "   \n", %({"event":"st)].join
      expect(poll(content)).to eq("[build] pipeline os · stage 12/40 org.osbuild.rpm · 5m12s")
    end

    it "keeps a record line that contains spaces whole" do
      expect(poll(%({"event": "phase", "phase": "build", "elapsed_s": 61}\n))).to eq("[build] phase build · 1m01s")
    end

    it "reads only the last 64 KiB" do
      huge = line("event" => "phase", "phase" => "build", "message" => "x" * 70_000)
      expect(poll(huge)).to eq("[build] unreadable progress record")
      expect(poll("#{'y' * 70_000}\n#{line(stage)}")).to eq("[build] pipeline os · stage 12/40 org.osbuild.rpm · 5m12s")
    end

    it "reports unreadable records" do
      ['{"event":"stage","pip', "not json at all", "[1,2,3]", '"text"'].each do |content|
        expect(poll("#{content}\n")).to eq("[build] unreadable progress record")
      end
    end

    it "reads the tail as raw bytes and exposes the last line as UTF-8" do
      File.binwrite(file, line(stage))
      tail = described_class.tail_bytes(file)
      expect(tail).to eq(line(stage))
      expect(tail.encoding).to eq(Encoding::ASCII_8BIT)
      last = described_class.last_complete_line(file)
      expect(last).to eq(JSON.generate(stage))
      expect(last.encoding).to eq(Encoding::UTF_8)
    end
  end

  describe "record formatting" do
    def format(record) = described_class.for_record(record)

    it "formats a stage record with and without a total" do
      expect(format(stage)).to eq("[build] pipeline os · stage 12/40 org.osbuild.rpm · 5m12s")
      expect(format(stage.merge("total" => nil, "elapsed_s" => 42)))
        .to eq("[build] pipeline os · stage 12 org.osbuild.rpm · 0m42s")
    end

    it "formats a phase record, including one with a nil stage" do
      expect(format("event" => "phase", "phase" => "manifest", "stage" => nil, "elapsed_s" => 8))
        .to eq("[build] phase manifest · 0m08s")
    end

    it "formats a result record" do
      expect(format("event" => "result", "status" => "FINISHED", "exit_code" => 0, "elapsed_s" => 3725))
        .to eq("[build] FINISHED exit 0 · 1h02m05s")
    end

    it "tolerates records with missing keys" do
      expect(format({})).to eq("[build] phase starting · 0m00s")
      expect(format("event" => "result")).to eq("[build]  exit  · 0m00s")
      expect(format("stage" => "s")).to eq("[build] pipeline  · stage  s · 0m00s")
      expect(format("stage" => "s", "total" => 3)).to eq("[build] pipeline  · stage /3 s · 0m00s")
    end

    it "strips control characters from every field" do
      expect(format("event" => "result", "status" => "FIN\e\aISHED", "exit_code" => "1\r\n"))
        .to eq("[build] FINISHED exit 1 · 0m00s")
      expect(format("phase" => "bu\nil\td")).to eq("[build] phase build · 0m00s")
      expect(format("pipeline" => "o\es\e", "stage" => "rp\r\nm", "step" => "1\n2", "total" => "4\x000"))
        .to eq("[build] pipeline os · stage 12/40 rpm · 0m00s")
      expect(format("stage" => "rpm", "step" => "1\e2")).to eq("[build] pipeline  · stage 12 rpm · 0m00s")
    end

    it "replaces invalid bytes with ? in every field" do
      bad = "\xff".b
      expect(format("event" => "result", "status" => "OK#{bad}".b, "exit_code" => "1#{bad}".b))
        .to eq("[build] OK? exit 1? · 0m00s")
      expect(format("phase" => "b#{bad}".b)).to eq("[build] phase b? · 0m00s")
      expect(format("pipeline" => "o#{bad}".b, "stage" => "s#{bad}".b, "step" => "1#{bad}".b, "total" => "2#{bad}".b))
        .to eq("[build] pipeline o? · stage 1?/2? s? · 0m00s")
    end

    it "leaves the caller's frozen values untouched" do
      expect(format("stage" => "rpm", "pipeline" => "os")).to eq("[build] pipeline os · stage  rpm · 0m00s")
    end
  end

  describe "inline rendering" do
    def inline(record, spinner_idx: 0) = described_class.inline_for_record(record, spinner_idx: spinner_idx)

    it "exposes the pinned bar width and spinner set" do
      expect(described_class::BAR_WIDTH).to eq(20)
      expect(described_class::SPINNERS).to eq(["⠋", "⠙", "⠹", "⠸", "⠼", "⠴", "⠦", "⠧", "⠇", "⠏"])
      expect(described_class::SPINNERS).to be_frozen
    end

    it "renders the progress bar with filled and empty cells and an integer percent" do
      expect(described_class.progress_bar(10, 20)).to eq("[██████████░░░░░░░░░░] 50%")
      expect(described_class.progress_bar(12, 40)).to eq("[██████░░░░░░░░░░░░░░] 30%")
      expect(described_class.progress_bar(0, 40)).to eq("[░░░░░░░░░░░░░░░░░░░░] 0%")
      expect(described_class.progress_bar(3, 4, width: 8)).to eq("[██████░░] 75%")
    end

    it "clamps the bar at both ends and tolerates unusable step or total values" do
      expect(described_class.progress_bar(80, 40)).to eq("[████████████████████] 100%")
      expect(described_class.progress_bar(-5, 40)).to eq("[░░░░░░░░░░░░░░░░░░░░] 0%")
      expect(described_class.progress_bar(nil, 40)).to eq("[░░░░░░░░░░░░░░░░░░░░] 0%")
      expect(described_class.progress_bar(3, nil)).to eq("[░░░░░░░░░░░░░░░░░░░░] 0%")
      expect(described_class.progress_bar("12", "40")).to eq("[██████░░░░░░░░░░░░░░] 30%")
    end

    it "renders a stage record with step and total as a progress bar line" do
      bar_line = "[build] [██████░░░░░░░░░░░░░░] 30% · pipeline os · stage 12/40 org.osbuild.rpm · 5m12s"
      expect(inline(stage)).to eq(bar_line)
      expect(inline(stage.merge("step" => 40, "elapsed_s" => 600)))
        .to eq("[build] [████████████████████] 100% · pipeline os · stage 40/40 org.osbuild.rpm · 10m00s")
    end

    it "renders a stage record without a total with the spinner" do
      expect(inline(stage.merge("total" => nil, "elapsed_s" => 42)))
        .to eq("[build] [⠋] · pipeline os · stage 12 org.osbuild.rpm · 0m42s")
      expect(inline(stage.merge("total" => nil, "elapsed_s" => 42), spinner_idx: 3))
        .to eq("[build] [⠸] · pipeline os · stage 12 org.osbuild.rpm · 0m42s")
    end

    it "renders a phase record with the spinner, defaulting a missing phase to starting" do
      expect(inline({ "event" => "phase", "phase" => "manifest", "elapsed_s" => 8 }))
        .to eq("[build] [⠋] · phase manifest · 0m08s")
      expect(inline({})).to eq("[build] [⠋] · phase starting · 0m00s")
    end

    it "renders a result record without a spinner" do
      expect(inline({ "event" => "result", "status" => "FINISHED", "exit_code" => 0, "elapsed_s" => 3725 }))
        .to eq("[build] FINISHED exit 0 · 1h02m05s")
      expect(inline({ "event" => "result", "status" => "FAILED", "exit_code" => 3, "elapsed_s" => 1 }, spinner_idx: 7))
        .to eq("[build] FAILED exit 3 · 0m01s")
    end

    it "cycles the spinner by the tick count" do
      expect(described_class.spinner(10)).to eq("⠋")
      expect(described_class.spinner(12)).to eq("⠹")
      expect(described_class.spinner(-1)).to eq("⠏")
      expect(inline({ "event" => "phase", "phase" => "build", "elapsed_s" => 1 }, spinner_idx: 10))
        .to eq("[build] [⠋] · phase build · 0m01s")
    end

    it "renders the waiting line with the spinner" do
      expect(described_class.inline_waiting).to eq("[build] [⠋] waiting for progress file")
      expect(described_class.inline_waiting(spinner_idx: 1)).to eq("[build] [⠙] waiting for progress file")
    end

    it "renders the first spinner frame by default when no tick is given" do
      expect(described_class.inline_for_record({ "phase" => "build", "elapsed_s" => 1 }))
        .to eq("[build] [⠋] · phase build · 0m01s")
      expect(described_class.inline_for_record({ "stage" => "rpm", "pipeline" => "os", "elapsed_s" => 1 }))
        .to eq("[build] [⠋] · pipeline os · stage  rpm · 0m01s")
    end

    it "renders a phase line while the stage key is present but nil" do
      expect(described_class.inline_for_record({ "stage" => nil, "phase" => "build", "elapsed_s" => 1 }))
        .to eq("[build] [⠋] · phase build · 0m01s")
    end

    it "strips control characters from the inline phase line" do
      expect(described_class.inline_for_record({ "phase" => "bu\nld", "elapsed_s" => 1 }))
        .to eq("[build] [⠋] · phase buld · 0m01s")
    end

    it "renders the spinner line while step or total is unusable" do
      base = { "event" => "stage", "pipeline" => "os", "stage" => "rpm", "elapsed_s" => 1 }
      expect(described_class.inline_for_record(base.merge("step" => nil, "total" => 40)))
        .to eq("[build] [⠋] · pipeline os · stage /40 rpm · 0m01s")
      expect(described_class.inline_for_record(base.merge("total" => 40)))
        .to eq("[build] [⠋] · pipeline os · stage /40 rpm · 0m01s")
      expect(described_class.inline_for_record(base.merge("step" => 12)))
        .to eq("[build] [⠋] · pipeline os · stage 12 rpm · 0m01s")
    end

    describe "inline_for_file" do
      def inline_poll(content, spinner_idx: 0)
        File.binwrite(file, content)
        described_class.inline_for_file(file, spinner_idx: spinner_idx)
      end

      it "renders the last complete record inline" do
        bar_line = "[build] [██████░░░░░░░░░░░░░░] 30% · pipeline os · stage 12/40 org.osbuild.rpm · 5m12s"
        expect(inline_poll(line(stage))).to eq(bar_line)
        expect(inline_poll("#{line(stage)}{\"event\":\"st")).to eq(bar_line)
      end

      it "returns a waiting line with the spinner when the file is missing, partial or blank" do
        expect(described_class.inline_for_file(file)).to eq("[build] [⠋] waiting for progress file")
        expect(inline_poll(%({"event":"phase","phase":"build","elapsed_s":1}), spinner_idx: 1))
          .to eq("[build] [⠙] waiting for progress file")
        expect(inline_poll("\n  \n\n", spinner_idx: 2)).to eq("[build] [⠹] waiting for progress file")
      end

      it "returns a waiting line when the newest record is unreadable" do
        ['{"event":"stage","pip', "not json at all", "[1,2,3]", '"text"'].each do |content|
          expect(inline_poll("#{content}\n")).to eq("[build] [⠋] waiting for progress file")
        end
      end

      it "passes the tick through to the inline renderer" do
        expect(inline_poll(line({ "event" => "phase", "phase" => "build", "elapsed_s" => 1 }), spinner_idx: 3))
          .to eq("[build] [⠸] · phase build · 0m01s")
      end
    end

    it "keeps for_file and for_record backward compatible" do
      File.binwrite(file, line(stage))
      expect(described_class.for_file(file)).to eq("[build] pipeline os · stage 12/40 org.osbuild.rpm · 5m12s")
      expect(described_class.for_record(stage)).to eq("[build] pipeline os · stage 12/40 org.osbuild.rpm · 5m12s")
      expect(described_class.for_file(file)).not_to include("█")
    end
  end
end
