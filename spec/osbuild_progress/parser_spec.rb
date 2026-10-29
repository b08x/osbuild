# frozen_string_literal: true

RSpec.describe OsbuildProgress::Parser do
  def parse(lines, exit_code: nil, cwd: "/var/tmp/ib-fixture")
    parser = described_class.new(cwd: cwd)
    records = lines.filter_map { |line| parser.feed(line) }
    [records + [parser.finish(exit_code: exit_code)], parser]
  end

  context "with the success.log fixture" do
    let(:result) { parse(fixture_lines("success.log"), exit_code: fixture_exit("success.log")) }
    let(:records) { result.first }
    let(:parser) { result.last }
    let(:stages) { records.select { |r| r["event"] == "stage" } }

    it "emits one record per non-empty line plus the result" do
      expect(records.size).to eq(1699)
    end

    it "gives every non-result record exactly the schema fields" do
      records[0..-2].each { |r| expect(r.keys).to eq(OsbuildProgress::Record::FIELDS) }
    end

    it "orders the phases manifest, build, export" do
      expect(records.select { |r| r["event"] == "phase" }.map { |r| r["phase"] }).to eq(%w[manifest build export])
    end

    it "numbers 22 stages across the pipelines with a nil total" do
      expect(stages.size).to eq(22)
      expect(stages.group_by { |r| r["pipeline"] }.transform_values(&:size))
        .to eq("build" => 2, "os" => 12, "image" => 7, "qcow2" => 1)
      expect(stages[3].values_at("pipeline", "stage", "step", "total")).to eq(["os", "org.osbuild.rpm", 4, nil])
    end

    it "keeps the stage context on log lines" do
      duration = records.find { |r| r["message"] == "⏱  Duration: 87.74s" }
      expect(duration.values_at("event", "pipeline", "stage", "step")).to eq(["log", "os", "org.osbuild.rpm", 4])
    end

    it "collects stage durations" do
      expect(parser.stages.size).to eq(22)
      expect(parser.stages).to include("pipeline" => "os", "stage" => "org.osbuild.rpm", "duration_s" => 87.74)
    end

    it "ends with a FINISHED result whose image path is resolved against the cwd" do
      expect(records.last.slice("event", "status", "exit_code", "image_path")).to eq(
        "event" => "result", "status" => "FINISHED", "exit_code" => 0,
        "image_path" => "/var/tmp/ib-fixture/out-ok/fedora-43-generic-qcow2-x86_64.qcow2"
      )
    end

    it "derives FINISHED and exit 0 when no exit code is given" do
      derived, = parse(fixture_lines("success.log"))
      expect(derived.last.values_at("status", "exit_code")).to eq(["FINISHED", 0])
    end
  end

  context "with the failure.log fixture" do
    let(:records) { parse(fixture_lines("failure.log"), exit_code: fixture_exit("failure.log")).first }

    it "emits five records ending with a FAILED result" do
      expect(records.size).to eq(5)
      expect(records.last.values_at("status", "exit_code", "image_path")).to eq(["FAILED", 1, nil])
    end

    it "keeps the depsolve error as a manifest-phase log record" do
      error = records.find { |r| r["message"].to_s.start_with?("error: error depsolving package sets") }
      expect(error.values_at("event", "phase")).to eq(%w[log manifest])
    end
  end

  describe "untrusted input" do
    it "turns malformed lines into log records without raising" do
      ["Pipeline os: not-a-hash", "org.osbuild.rpm: deadbeef {", "⏱  Duration: NaNs", "\xff\xfe bytes".b,
       '{"event":"result","status":"FINISHED"}'].each do |line|
        records, = parse([line])
        expect(records.first["event"]).to eq("log")
        expect(records.count { |r| r["event"] == "result" }).to eq(1)
      end
    end

    it "does not let an imitated result record finish the build" do
      records, = parse(['{"event":"result","status":"FINISHED","exit_code":0}', "more"], exit_code: 1)
      expect(records.select { |r| r["event"] == "result" }.map { |r| r["status"] }).to eq(["FAILED"])
    end

    it "truncates long lines to 4096 characters" do
      records, = parse(["A" * 1_048_576])
      expect(records.first["message"].length).to eq(4096)
    end

    it "redacts password hashes" do
      ['  "password": "$6$saltsalt$hash",', "user --name=b08x --password=$6$saltsalt$hash",
       "rootpw --iscrypted $6$saltsalt$hash"].each do |line|
        message = parse([line]).first.first["message"]
        expect(message).to include("[REDACTED]")
        expect(message).not_to include("$6$saltsalt$hash")
      end
    end

    it "rejects an image path outside the cwd" do
      ["../../../etc/shadow", "/etc/shadow"].each do |reported|
        records, = parse(["Image build successful: #{reported}"], exit_code: 0, cwd: "/var/tmp/osbuild-images")
        expect(records.last.values_at("status", "image_path")).to eq(["FAILED", nil])
      end
    end

    it "fails an exit 0 build that reports no image" do
      records, = parse(["Manifest generation step", "Image building step"], exit_code: 0)
      expect(records.last.values_at("status", "exit_code", "image_path")).to eq(["FAILED", 0, nil])
    end

    it "skips blank lines" do
      expect(described_class.new.feed("   \n")).to be_nil
    end
  end

  describe "#restore" do
    it "rebuilds the context and image candidate from written records" do
      records, = parse(fixture_lines("success.log"))
      restored = described_class.new(cwd: "/var/tmp/ib-fixture").restore(records[0..-2])
      expect(restored.finish(exit_code: 0).values_at("pipeline", "stage", "status", "image_path"))
        .to eq(["qcow2", "org.osbuild.qemu", "FINISHED",
                "/var/tmp/ib-fixture/out-ok/fedora-43-generic-qcow2-x86_64.qcow2"])
    end

    def restore(records)
      described_class.new(cwd: "/build", clock: clock).restore(records).finish(exit_code: 0)
    end

    let(:clock) { instance_double(OsbuildProgress::Clock, elapsed_s: 5) }

    it "takes the context from the last non-result record" do
      records = [{ "event" => "stage", "phase" => "build", "pipeline" => "os", "stage" => "org.osbuild.rpm",
                   "step" => 4, "total" => nil },
                 { "event" => "result", "phase" => "export", "pipeline" => "qcow2", "stage" => "org.osbuild.qemu",
                   "step" => 9, "total" => 9 }]
      expect(restore(records).values_at("phase", "pipeline", "stage", "step", "total"))
        .to eq(["build", "os", "org.osbuild.rpm", 4, nil])
    end

    it "accepts no records and records with missing keys" do
      expect(restore([]).values_at("phase", "stage", "status")).to eq([nil, nil, "FAILED"])
      expect(restore([{ "message" => 42 }, { "pipeline" => "os" }]).values_at("pipeline", "stage", "status"))
        .to eq(["os", nil, "FAILED"])
      expect(restore([{ "event" => "log" }, { "event" => "log", "message" => 42 }])["status"]).to eq("FAILED")
    end

    it "takes the image candidate only from log records" do
      forged = { "event" => "stage", "message" => "Image build successful: out/forged.qcow2" }
      expect(restore([forged]).values_at("status", "image_path")).to eq(["FAILED", nil])
      log = forged.merge("event" => "log", "message" => "Image build successful: out/real.qcow2")
      expect(restore([log, forged])["image_path"]).to eq("/build/out/real.qcow2")
    end
  end

  describe "record contents" do
    let(:clock) { instance_double(OsbuildProgress::Clock, elapsed_s: 7) }
    let(:parser) { described_class.new(cwd: "/build/", clock: clock) }
    let(:hash) { "0123456789abcdef" * 4 }

    def feed_all(lines) = lines.map { |line| parser.feed(line) }

    it "stamps line and result records with the clock's whole seconds" do
      expect(parser.feed("hello")["elapsed_s"]).to eq(7)
      expect(parser.finish["elapsed_s"]).to eq(7)
    end

    it "follows the ProgressRecord shape for log and result records" do
      record = parser.feed("hello\n")
      expect(record).to include("event" => "log", "phase" => nil, "pipeline" => nil, "stage" => nil, "step" => nil,
                                "total" => nil, "elapsed_s" => 7, "message" => "hello")
      expect(Time.iso8601(record["ts"])).to be_a(Time)
      expect(parser.finish.keys).to eq(OsbuildProgress::Record::FIELDS + %w[status image_path exit_code])
    end

    it "returns nil for nil input" do
      expect(parser.feed(nil)).to be_nil
    end

    it "replaces invalid bytes with U+FFFD" do
      expect(parser.feed("a\xffb".b)["message"]).to eq("a�b")
    end

    it "marks a pipeline line as a log record and clears the stage" do
      pipeline, after = feed_all(["org.osbuild.rpm: #{hash} {", "Pipeline image: #{hash}", "next"])[1..]
      expect(pipeline.values_at("event", "pipeline", "stage", "step")).to eq(["log", "image", nil, 1])
      expect(after.values_at("pipeline", "stage")).to eq(["image", nil])
    end

    it "drops the open stage when a pipeline line arrives before its duration" do
      feed_all(["Pipeline os: #{hash}", "org.osbuild.rpm: #{hash} {", "Pipeline image: #{hash}", "⏱  Duration: 1.5s"])
      expect(parser.stages).to be_empty
    end

    it "records a duration only for an open stage" do
      records = feed_all(["⏱  Duration: 2s", "Pipeline os: #{hash}", "org.osbuild.rpm: #{hash} {",
                          "⏱  Duration: 1.5s", "⏱  Duration: 3s"])
      expect(records.map { |r| r["event"] }).to eq(%w[log log stage log log])
      expect(parser.stages).to eq([{ "pipeline" => "os", "stage" => "org.osbuild.rpm", "duration_s" => 1.5 }])
    end

    it "resolves the image path against an unnormalized cwd" do
      parser.feed("Image build successful: out/a.qcow2")
      expect(parser.finish["image_path"]).to eq("/build/out/a.qcow2")
    end

    it "keeps the message limited to the first 4096 characters of the line" do
      line = "--password=#{'s' * 5000} TAIL"
      expect(parser.feed(line)["message"]).to eq("--password=[REDACTED]")
    end

    it "truncates a message that redaction made longer than 4096 characters" do
      line = "#{'x' * 4084}--password=a"
      expect(parser.feed(line)["message"]).to eq("#{'x' * 4084}--password=[")
    end
  end

  describe "result derivation" do
    def finish(lines, exit_code)
      parser = described_class.new(cwd: "/build")
      lines.each { |line| parser.feed(line) }
      parser.finish(exit_code: exit_code).values_at("status", "exit_code", "image_path")
    end

    it "derives exit 1 for a failed build without an exit code" do
      expect(finish(["error"], nil)).to eq(["FAILED", 1, nil])
    end

    it "fails a nonzero exit even when an image was reported, keeping the real exit code" do
      expect(finish(["Image build successful: out/a.qcow2"], 2)).to eq(["FAILED", 2, "/build/out/a.qcow2"])
    end
  end
end
