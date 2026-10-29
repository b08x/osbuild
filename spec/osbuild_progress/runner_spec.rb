# frozen_string_literal: true

require "stringio"

RSpec.describe OsbuildProgress::Runner do
  let(:clock) { instance_double(OsbuildProgress::Clock, elapsed_s: 3) }
  let(:parser) { OsbuildProgress::Parser.new(cwd: "/build", clock: clock) }
  let(:records) { [] }
  let(:writer) do
    instance_double(OsbuildProgress::Writer).tap { |w| allow(w).to receive(:write) { |record| records << record } }
  end

  def runner(script, chdir: Dir.pwd)
    described_class.new(["sh", "-c", script], parser: parser, writer: writer, chdir: chdir)
  end

  it "returns the exit code and writes one record per non-blank line of both streams" do
    run = runner("echo one; echo; echo two >&2; exit 3")
    expect(run.run).to eq(3)
    expect(run.tails).to eq(out: ["one", ""], err: ["two"])
    expect(records.map { |r| r.values_at("event", "elapsed_s", "message") })
      .to contain_exactly(["log", 3, "one"], ["log", 3, "two"])
  end

  it "feeds the parser so stage context carries across lines" do
    hash = "0" * 64
    runner("printf 'Pipeline os: #{hash}\\norg.osbuild.rpm: #{hash} {\\n'").run
    expect(records.last.values_at("event", "pipeline", "stage", "step"))
      .to eq(["stage", "os", "org.osbuild.rpm", 1])
  end

  it "returns 128 plus the signal number when the command is killed" do
    expect(runner("kill -TERM $$").run).to eq(128 + Signal.list.fetch("TERM"))
  end

  it "derives the signal code from the terminating signal, not the raw wait status" do
    status = instance_double(Process::Status, exitstatus: nil, termsig: 6, to_i: 134)
    wait = instance_double(Process::Waiter, value: status)
    allow(Open3).to receive(:popen3).and_yield(StringIO.new, StringIO.new, StringIO.new, wait)
    expect(runner("true").run).to eq(134)
  end

  it "reads output as UTF-8 whatever the default external encoding" do
    old = Encoding.default_external
    silence = $VERBOSE
    $VERBOSE = nil
    Encoding.default_external = Encoding::BINARY
    run = runner("printf 'caf\\303\\251\\n'")
    run.run
    expect(run.tails[:out]).to eq(["café"])
  ensure
    Encoding.default_external = old
    $VERBOSE = silence
  end

  it "reads output as raw bytes even when Ruby would transcode text-mode IO" do
    run = runner("printf 'caf\\303\\251\\n'")
    with_transcoding_defaults { run.run }
    expect(run.tails[:out]).to eq(["café"])
    expect(records.map { |r| r["message"] }).to eq(["café"])
  end

  # A parser that sleeps inside feed: two threads in feed at once, or a run
  # that returns before both streams are drained, would show in the counters.
  it "feeds the raw lines one at a time and drains both streams before returning" do
    guard = Mutex.new
    inside = 0
    overlap = 0
    fed = []
    slow = Object.new
    slow.define_singleton_method(:feed) do |line|
      guard.synchronize { overlap = [overlap, inside += 1].max }
      sleep 0.02
      guard.synchronize do
        inside -= 1
        fed << [line.encoding, line.chomp]
      end
      nil
    end
    script = "for i in 1 2 3 4 5; do echo o$i; echo e$i >&2; done"
    described_class.new(["sh", "-c", script], parser: slow, writer: writer).run
    expect(overlap).to eq(1)
    expect(fed).to match_array(%w[o e].product(%w[1 2 3 4 5]).map { |s, i| [Encoding::BINARY, "#{s}#{i}"] })
  end

  it "runs the command in the given directory with stdin closed" do
    Dir.mktmpdir("runner-spec") do |dir|
      run = runner("pwd; cat; echo done", chdir: dir)
      expect(run.run).to eq(0)
      expect(run.tails[:out]).to eq([File.realpath(dir), "done"])
    end
  end

  it "passes argv without a shell" do
    run = described_class.new(["echo", "$HOME;", "x"], parser: parser, writer: writer)
    run.run
    expect(run.tails[:out]).to eq(["$HOME; x"])
  end

  it "keeps the last 50 lines of each stream, scrubbed" do
    run = runner("seq 1 60; printf 'a\\377b\\r\\n' >&2")
    run.run
    expect(run.tails[:out]).to eq((11..60).map(&:to_s))
    expect(run.tails[:err]).to eq(["a?b"])
  end

  it "splits lines longer than the line limit" do
    run = runner("head -c #{OsbuildProgress::CLI::LINE_LIMIT + 10} /dev/zero | tr '\\0' x")
    run.run
    expect(run.tails[:out].map(&:size)).to eq([OsbuildProgress::CLI::LINE_LIMIT, 10])
  end
end
