# frozen_string_literal: true

RSpec.describe OsbuildProgress::Record do
  let(:time) { Time.utc(2026, 10, 29, 8, 0, 0) }

  describe "building records" do
    it "fills every base field in schema order from the context" do
      context = { phase: "build", pipeline: "os", stage: "org.osbuild.rpm", step: 4, total: 9, other: "x" }
      record = described_class.build(event: "stage", elapsed_s: 12, context: context, message: "m", time: time)
      expect(record).to eq("ts" => "2026-10-29T08:00:00Z", "event" => "stage", "phase" => "build", "pipeline" => "os",
                           "stage" => "org.osbuild.rpm", "step" => 4, "total" => 9, "elapsed_s" => 12,
                           "message" => "m")
      expect(record.keys).to eq(described_class::FIELDS)
    end

    it "defaults to an empty context, no message and the current time" do
      record = described_class.build(event: "log", elapsed_s: 0)
      expect(record.values_at("phase", "pipeline", "stage", "step", "total", "message")).to all(be_nil)
      expect(Time.iso8601(record["ts"])).to be_within(5).of(Time.now)
    end
  end

  describe "the header record" do
    it "names the blueprint without its directory and .toml suffix" do
      record = described_class.header(blueprint: "/srv/blueprints/b08x.toml", distro: "fedora-43", image_type: "qcow2")
      expect(record.values_at("event", "elapsed_s", "message"))
        .to eq(["log", 0, "build blueprint=b08x distro=fedora-43 image_type=qcow2"])
      expect(record.keys).to eq(described_class::FIELDS)
    end

    it "keeps other suffixes, accepts a nil blueprint and an elapsed time" do
      expect(described_class.header(blueprint: "a.json", distro: "d", image_type: "t", elapsed_s: 9)
        .values_at("elapsed_s", "message")).to eq([9, "build blueprint=a.json distro=d image_type=t"])
      expect(described_class.header(blueprint: nil, distro: "d", image_type: "t")["message"])
        .to eq("build blueprint= distro=d image_type=t")
    end

    it "parses a header message back into its parts" do
      message = described_class.header(blueprint: "b.toml", distro: "d", image_type: "t")["message"]
      expect(described_class.parse_header(message)).to eq(blueprint: "b", distro: "d", image_type: "t")
      expect(described_class.parse_header("build blueprint= distro= image_type="))
        .to eq(blueprint: "", distro: "", image_type: "")
    end

    it "returns nil for any other message" do
      [nil, 42, "", "xbuild blueprint=b distro=d image_type=t", "build blueprint=b distro=d image_type=t x",
       "build blueprint=b distro=d image_type=t\nmore", "build blueprint=b b distro=d image_type=t"].each do |message|
        expect(described_class.parse_header(message)).to be_nil
      end
    end
  end

  describe "validation" do
    let(:record) do
      { "ts" => "2026-10-29T08:00:00Z", "event" => "result", "phase" => "export", "pipeline" => "qcow2",
        "stage" => "org.osbuild.qemu", "step" => 22, "total" => nil, "elapsed_s" => 100, "message" => nil,
        "status" => "FINISHED", "image_path" => "/build/a.qcow2", "exit_code" => 0 }
    end

    it "accepts a complete record and a minimal one" do
      expect(described_class.valid?(record)).to be(true)
      described_class::EVENTS.each { |event| expect(described_class.valid?("event" => event)).to be(true) }
      described_class::PHASES.each do |phase|
        expect(described_class.valid?("event" => "phase", "phase" => phase)).to be(true)
      end
    end

    it "accepts a Hash subclass" do
      expect(described_class.valid?(Class.new(Hash).new.merge!("event" => "log"))).to be(true)
    end

    it "rejects non-hashes and unknown events or phases" do
      [nil, [], "record"].each { |value| expect(described_class.valid?(value)).to be(false) }
      expect(described_class.valid?({})).to be(false)
      expect(described_class.valid?(record.merge("event" => "other"))).to be(false)
      expect(described_class.valid?(record.merge("phase" => "other"))).to be(false)
    end

    it "rejects a wrong type in any integer or string field" do
      %w[step total elapsed_s exit_code].each do |key|
        expect(described_class.valid?(record.merge(key => "1"))).to be(false)
      end
      %w[pipeline stage message image_path].each do |key|
        expect(described_class.valid?(record.merge(key => 1))).to be(false)
      end
    end

    it "treats a nil value as absent" do
      expect(described_class.optional?(nil) { false }).to be(true)
      expect(described_class.optional?(3) { |value| value == 3 }).to be(true)
      expect(described_class.optional?(3) { |value| value == 4 }).to be(false)
    end
  end

  describe "elapsed time formatting" do
    {
      nil => "0m00s", -5 => "0m00s", 5.9 => "0m00s", "61" => "0m00s", 0 => "0m00s", 1 => "0m01s", 59 => "0m59s",
      60 => "1m00s", 3599 => "59m59s", 3600 => "1h00m00s", 3725 => "1h02m05s", 36_061 => "10h01m01s"
    }.each do |seconds, text|
      it "formats #{seconds.inspect} as #{text}" do
        expect(described_class.format_elapsed(seconds)).to eq(text)
      end
    end
  end
end
