# frozen_string_literal: true

require "stringio"

RSpec.describe OsbuildProgress::CLI do
  around do |example|
    Dir.mktmpdir("cli-spec") do |dir|
      @dir = dir
      example.run
    end
  end

  def run_cli(argv, input = "")
    out = StringIO.new
    err = StringIO.new
    code = described_class.new(argv, stdin: StringIO.new(input), stdout: out, stderr: err).run
    [code, out.string, err.string]
  end

  def stripped(name)
    fixture_lines(name).map { |l| "#{l}\n" }.join
  end

  def records(path)
    File.readlines(path).map { |l| JSON.parse(l) }
  end

  let(:file) { File.join(@dir, "manual-1700000000.progress.jsonl") }
  let(:link) { File.join(@dir, "current.progress.jsonl") }

  it "passes input through and writes the progress file and link" do
    code, out, = run_cli(["--file", file, "--link", link, "--cwd", @dir], stripped("success.log"))
    expect(code).to eq(0)
    expect(out.b).to eq(stripped("success.log").b)
    expect(records(file).size).to eq(1699)
    expect(File.readlink(link)).to eq(file)
    expect(records(file).last.values_at("status", "exit_code")).to eq(["FINISHED", 0])
  end

  it "derives FAILED and exit 1 from the failure output" do
    run_cli(["--file", file], stripped("failure.log"))
    expect(records(file).last.values_at("event", "status", "exit_code")).to eq(["result", "FAILED", 1])
  end

  it "appends the result with the real exit code in --result mode" do
    run_cli(["--file", file, "--defer-result", "--cwd", @dir], stripped("success.log"))
    expect(records(file).map { |r| r["event"] }).not_to include("result")
    code, = run_cli(["--file", file, "--result", "3", "--cwd", @dir])
    expect(code).to eq(0)
    expect(records(file).last.values_at("status", "exit_code")).to eq(["FAILED", 3])
  end

  it "reports the image path in --result mode for a zero exit" do
    run_cli(["--file", file, "--defer-result", "--cwd", @dir], stripped("success.log"))
    run_cli(["--file", file, "--result", "0", "--cwd", @dir])
    expect(records(file).last["image_path"]).to eq(File.join(@dir, "out-ok/fedora-43-generic-qcow2-x86_64.qcow2"))
  end

  it "requires --file" do
    code, _out, err = run_cli([])
    expect(code).not_to eq(0)
    expect(err).to include("--file")
  end

  it "refuses a symlinked --file" do
    victim = File.join(@dir, "victim.txt")
    File.write(victim, "untouched")
    File.symlink(victim, file)
    code, = run_cli(["--file", file], stripped("success.log"))
    expect(code).not_to eq(0)
    expect(File.read(victim)).to eq("untouched")
  end

  it "keeps passing input through and exits 1 when the progress file cannot be opened" do
    File.write(File.join(@dir, "blocker"), "")
    blocked = File.join(@dir, "blocker", "x", "a.progress.jsonl")
    code, out, err = run_cli(["--file", blocked], stripped("success.log"))
    expect(code).to eq(1)
    expect(out.b).to eq(stripped("success.log").b)
    expect(err).to include("cannot create the directory", "passing input through without a progress file")
    expect(err).not_to include("Usage:")
  end

  it "reads, writes and reports on the process streams by default" do
    streams = [$stdin, $stdout, $stderr]
    $stdin = StringIO.new("hello\n")
    $stdout = StringIO.new
    $stderr = StringIO.new
    codes = [described_class.new(["--file", file]).run, described_class.new([]).run]
    expect([codes, $stdout.string]).to eq([[0, 2], "hello\n"])
    expect($stderr.string).to start_with("osbuild-progress-parse: --file PATH is required\n")
  ensure
    $stdin, $stdout, $stderr = streams
  end

  it "leaves the caller's argv untouched" do
    argv = ["--file", file]
    described_class.new(argv, stdin: StringIO.new, stdout: StringIO.new, stderr: StringIO.new).run
    expect(argv).to eq(["--file", file])
  end

  it "prints the message and the usage when --file is missing" do
    expect(run_cli([])).to eq([2, "", "osbuild-progress-parse: --file PATH is required\n#{described_class::USAGE}"])
  end

  it "resolves the image path against --cwd" do
    run_cli(["--file", file, "--cwd", @dir], stripped("success.log"))
    expect(records(file).last["image_path"]).to eq(File.join(@dir, "out-ok/fedora-43-generic-qcow2-x86_64.qcow2"))
  end

  it "flushes each line downstream before reading the next" do
    out = StringIO.new
    events = []
    %i[write flush].each do |name|
      allow(out).to receive(name).and_wrap_original do |original, *args|
        events << name
        original.call(*args)
      end
    end
    described_class.new(["--file", file], stdin: StringIO.new("a\nb\n"), stdout: out, stderr: StringIO.new).run
    expect(events).to eq(%i[write flush write flush])
  end

  it "splits input lines longer than the line limit into separate records" do
    input = "#{'x' * (described_class::LINE_LIMIT + 10)}\n"
    code, out, = run_cli(["--file", file], input)
    expect([code, out.b]).to eq([0, input.b])
    logs = records(file).select { |r| r["event"] == "log" }
    expect(logs.size).to eq(2)
    expect(logs.last["message"]).to eq("x" * 10)
  end

  it "passes bytes through and reads records back unaltered when Ruby would transcode text-mode IO" do
    input = "Image build successful: café.qcow2\n"
    out_path = File.join(@dir, "stdout")
    quiet = { stdout: StringIO.new, stderr: StringIO.new }
    with_transcoding_defaults do
      reader, feeder = IO.pipe
      feeder.binmode.write(input)
      feeder.close
      File.open(out_path, "w") do |out|
        argv = ["--file", file, "--cwd", @dir, "--defer-result"]
        described_class.new(argv, stdin: reader, stdout: out, stderr: StringIO.new).run
      end
      reader.close
      described_class.new(["--file", file, "--result", "0", "--cwd", @dir], stdin: StringIO.new, **quiet).run
    end
    expect(File.binread(out_path)).to eq(input.b)
    expect(records(file).last["image_path"]).to eq(File.join(@dir, "café.qcow2"))
  end

  describe "the writer" do
    let(:writers) { [] }

    before do
      allow(OsbuildProgress::Writer).to receive(:open).and_wrap_original do |original, *args, **kwargs|
        original.call(*args, **kwargs).tap do |writer|
          allow(writer).to receive(:close).and_call_original
          writers << writer
        end
      end
    end

    it "is closed after a pass-through" do
      run_cli(["--file", file], "a\n")
      expect(writers.size).to eq(1)
      expect(writers.first).to have_received(:close)
    end

    it "never creates the file in --result mode and is closed" do
      File.write(file, "")
      run_cli(["--file", file, "--result", "0"])
      expect(OsbuildProgress::Writer).to have_received(:open).with(file, create: false)
      expect(writers.first).to have_received(:close)
    end
  end

  describe "--result" do
    def result_for(lines)
      File.binwrite(file, lines.map { |l| "#{l}\n" }.join)
      code, _out, err = run_cli(["--file", file, "--result", "0", "--cwd", @dir])
      expect(code).to eq(0), err
      JSON.parse(File.readlines(file).last)
    end

    it "continues the elapsed time from an integer elapsed_s on the last record, else from 0" do
      expect(result_for([JSON.generate("event" => "log", "elapsed_s" => 100)])["elapsed_s"]).to eq(100)
      expect(result_for([JSON.generate("event" => "log", "message" => "no elapsed_s")])["elapsed_s"]).to eq(0)
      expect(result_for([JSON.generate("event" => "log", "elapsed_s" => "12")])["elapsed_s"]).to eq(0)
      expect(result_for([])["elapsed_s"]).to eq(0)
    end

    it "scrubs invalid UTF-8 in restored records with U+FFFD" do
      line = %({"event":"log","elapsed_s":5,"message":"Image build successful: a#{"\xFF".b}b.qcow2"}).b
      result = result_for([line])
      expect(result.values_at("elapsed_s", "image_path")).to eq([5, File.join(@dir, "a�b.qcow2")])
    end

    it "refuses a symlinked --file" do
      File.symlink(File.join(@dir, "elsewhere.jsonl"), file)
      code, _out, err = run_cli(["--file", file, "--result", "0"])
      expect(code).to eq(2)
      expect(err).to include("osbuild-progress-parse: #{file} is a symlink; refusing to read through it")
    end

    it "reports a missing --file" do
      code, _out, err = run_cli(["--file", file, "--result", "0"])
      expect(code).to eq(2)
      expect(err).to include("osbuild-progress-parse: cannot read #{file}: No such file or directory")
    end

    it "skips malformed and non-object lines when restoring" do
      header = OsbuildProgress::Record.build(event: "log", elapsed_s: 7, message: "Image build successful: x.qcow2")
      File.write(file, "not json\n[1, 2]\n#{JSON.generate(header)}\n")
      code, = run_cli(["--file", file, "--result", "0", "--cwd", @dir])
      expect(code).to eq(0)
      result = JSON.parse(File.readlines(file).last)
      expect(result.values_at("status", "image_path")).to eq(["FINISHED", File.join(@dir, "x.qcow2")])
    end
  end

  describe "--poll-line" do
    def poll(line)
      File.write(file, "#{line}\n")
      run_cli(["--poll-line", file])[1].chomp
    end

    it "reports waiting when the file is missing" do
      expect(run_cli(["--poll-line", file])[1].chomp).to eq("[build] waiting for progress file")
    end

    it "exits 0 without requiring --file" do
      expect(run_cli(["--poll-line", file])).to eq([0, "[build] waiting for progress file\n", ""])
    end

    it "formats stage, phase and result records" do
      stage = { "event" => "stage", "pipeline" => "os", "stage" => "org.osbuild.rpm", "step" => 12, "total" => 40,
                "elapsed_s" => 312 }
      expect(poll(JSON.generate(stage))).to eq("[build] pipeline os · stage 12/40 org.osbuild.rpm · 5m12s")
      expect(poll(JSON.generate(stage.merge("total" => nil, "elapsed_s" => 42))))
        .to eq("[build] pipeline os · stage 12 org.osbuild.rpm · 0m42s")
      expect(poll(JSON.generate("event" => "phase", "phase" => "manifest", "elapsed_s" => 8)))
        .to eq("[build] phase manifest · 0m08s")
      expect(poll(JSON.generate("event" => "result", "status" => "FINISHED", "exit_code" => 0, "elapsed_s" => 3725)))
        .to eq("[build] FINISHED exit 0 · 1h02m05s")
    end

    it "never fails on unreadable lines" do
      ['{"event":"stage","pip', "not json at all", "[1,2,3]"].each do |line|
        expect(poll(line)).to start_with("[build] ")
      end
    end

    it "ignores a trailing partial line" do
      File.write(file, %({"event":"phase","phase":"build","elapsed_s":1}\n{"event":"st))
      expect(run_cli(["--poll-line", file])[1].chomp).to eq("[build] phase build · 0m01s")
    end
  end
  describe "--watch" do
    def run_watch(args, tty: false, out: StringIO.new)
      allow(out).to receive(:tty?).and_return(tty)
      err = StringIO.new
      code = described_class.new(args, stdin: StringIO.new, stdout: out, stderr: err).run
      [code, out.string, err.string]
    end

    def record_line(record) = "#{JSON.generate(record)}\n"

    let(:phase_record) { { "event" => "phase", "phase" => "build", "elapsed_s" => 0 } }
    let(:stage_record) do
      { "event" => "stage", "pipeline" => "os", "stage" => "rpm", "step" => 12, "total" => 40, "elapsed_s" => 312 }
    end
    let(:result_record) do
      { "event" => "result", "status" => "FINISHED", "exit_code" => 0, "elapsed_s" => 3 }
    end

    it "prints one line and returns the result exit code when the result record is already present" do
      File.write(file, record_line(result_record))
      expect(run_watch(["--watch", file, "--interval", "0.05"])).to eq([0, "[build] FINISHED exit 0 · 0m03s\n", ""])
      expect(run_watch(["--watch", file, "--interval", "0.05"], tty: true))
        .to eq([0, "\r[build] FINISHED exit 0 · 0m03s\e[K\n", ""])
    end

    it "returns a non-zero result exit code" do
      File.write(file, record_line(result_record.merge("exit_code" => 3, "status" => "FAILED")))
      expect(run_watch(["--watch", file, "--interval", "0.05"])).to eq([3, "[build] FAILED exit 3 · 0m03s\n", ""])
    end

    it "returns 0 for a result record without an exit code" do
      File.write(file, record_line("event" => "result"))
      expect(run_watch(["--watch", file, "--interval", "0.05"])).to eq([0, "[build]  exit  · 0m00s\n", ""])
    end

    it "redraws in place on a TTY and times out with 124" do
      File.write(file, record_line(phase_record))
      code, out, = run_watch(["--watch", file, "--interval", "0.05", "--timeout", "0.2"], tty: true)
      expect(code).to eq(124)
      frames = out[0, (out.index("[build] timed out") || -1)]
      expect(frames).to start_with("\r[build] [⠋] · phase build · 0m00s\e[K")
      expect(frames).to include("\r[build] [⠙] · phase build · 0m00s\e[K")
      expect(frames.scan("\e[K").size).to be >= 3
      expect(frames).not_to include("\n")
      expect(out).to end_with("[build] timed out\n")
    end

    it "prints one clean newline-terminated line per change on a non-TTY" do
      File.write(file, record_line(stage_record))
      code, out, = run_watch(["--watch", file, "--interval", "0.05", "--timeout", "0.15"])
      expect(code).to eq(124)
      expect(out).to eq("[build] [██████░░░░░░░░░░░░░░] 30% · pipeline os · stage 12/40 rpm · 5m12s\n" \
                        "[build] timed out\n")
    end

    it "keeps printing the waiting line with the cycling spinner while the progress file is missing" do
      missing = File.join(@dir, "absent.progress.jsonl")
      code, out, = run_watch(["--watch", missing, "--interval", "0.05", "--timeout", "0.12"])
      expect(code).to eq(124)
      expect(out).to start_with("[build] [⠋] waiting for progress file\n")
      expect(out).to include("[build] [⠙] waiting for progress file\n")
      expect(out).to end_with("[build] timed out\n")
    end

    it "keeps polling until the result record appears" do
      File.write(file, record_line(phase_record))
      writer = Thread.new do
        sleep 0.12
        File.open(file, "a") { |io| io.write(record_line(result_record.merge("elapsed_s" => 1))) }
      end
      code, out, = run_watch(["--watch", file, "--interval", "0.05", "--timeout", "5"])
      writer.join
      expect(code).to eq(0)
      expect(out).to start_with("[build] [⠋] · phase build · 0m00s\n")
      expect(out).to end_with("[build] FINISHED exit 0 · 0m01s\n")
    end

    it "flushes every frame so pipes do not stutter" do
      File.write(file, record_line(result_record))
      out = StringIO.new
      allow(out).to receive(:flush)
      run_watch(["--watch", file, "--interval", "0.05"], out: out)
      expect(out).to have_received(:flush).at_least(:once)
    end

    it "reports usage errors with exit code 2" do
      expect(run_watch(["--watch"])[0]).to eq(2)
      expect(run_watch(["--watch", file, "--interval", "0"])[0]).to eq(2)
      expect(run_watch(["--watch", file, "--interval", "abc"])[0]).to eq(2)
      expect(run_watch(["--watch", file, "--timeout", "-1"])[0]).to eq(2)
      _code, _out, err = run_watch(["--watch", file, "--interval", "0"])
      expect(err).to include("--interval SECONDS must be positive", "Usage:")
    end
  end
end
