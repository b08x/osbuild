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
end
