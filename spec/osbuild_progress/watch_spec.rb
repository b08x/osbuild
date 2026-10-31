# frozen_string_literal: true

# Test doubles for the Watch specs: a stdout the poller can treat as a TTY or
# a pipe, and a Watch whose monotonic clock and sleep are driven by the
# example. The driven clock starts away from zero so the deadline can never
# coincide with the timeout value itself, and every sleep argument is recorded
# instead of waited out, so the poller's timing is exact.
module WatchSpecHelpers
  # A stdout double that reports whether the poller treats it as a TTY and
  # counts the flushes it is given.
  class SpyOut
    attr_reader :string, :flushes

    def initialize(tty: false)
      @tty = tty
      @string = +""
      @flushes = 0
    end

    def tty? = @tty

    def write(chunk)
      @string << chunk
      chunk.bytesize
    end

    def flush = @flushes += 1
  end

  class DrivenWatch < OsbuildProgress::Watch
    attr_reader :slept

    # +result_after+ / +result+ end an otherwise endless poll (timeout: nil):
    # after that many recorded sleeps the result record is written to the
    # progress file, so the next tick finishes instead of looping forever.
    def initialize(path, interval:, timeout:, stdout:, result_after: nil, result: nil)
      @now = 100.0
      @slept = []
      @result_after = result_after
      @result = result
      super(path, interval: interval, timeout: timeout, stdout: stdout)
    end

    def clock = @now

    def sleep(seconds)
      @slept << seconds
      @now += seconds unless seconds.nil?
      @now += 0.01 if seconds == 0 # a zero sleep still passes wall-clock time
      return unless @result_after && @slept.size == @result_after

      File.write(@path, "#{JSON.generate(@result)}\n")
    end
  end
end

RSpec.describe OsbuildProgress::Watch do
  around do |example|
    Dir.mktmpdir("watch-spec") do |dir|
      @dir = dir
      example.run
    end
  end

  let(:file) { File.join(@dir, "watch.progress.jsonl") }

  def record_line(record) = "#{JSON.generate(record)}\n"

  let(:stage_record) do
    { "event" => "stage", "pipeline" => "os", "stage" => "rpm", "step" => 12, "total" => 40, "elapsed_s" => 312 }
  end
  let(:failed_result) do
    { "event" => "result", "status" => "FAILED", "exit_code" => "3", "elapsed_s" => 3 }
  end

  def driven(interval:, timeout:, tty: false, result_after: nil, result: nil)
    out = WatchSpecHelpers::SpyOut.new(tty: tty)
    watch = WatchSpecHelpers::DrivenWatch.new(file, interval: interval, timeout: timeout, stdout: out,
                                                    result_after: result_after, result: result)
    [watch, out]
  end

  it "exposes the timeout exit code as a constant" do
    expect(described_class::TIMEOUT_EXIT).to eq(124)
  end

  it "redraws in place on every tick on a TTY while the record is unchanged" do
    File.write(file, record_line(stage_record))
    watch, out = driven(interval: 1.0, timeout: 3.5, tty: true)
    expect(watch.run).to eq(124)
    bar_line = "[build] [██████░░░░░░░░░░░░░░] 30% · pipeline os · stage 12/40 rpm · 5m12s"
    # One in-place frame per tick, even though the rendered line never changes.
    expect(out.string).to eq("#{"\r#{bar_line}\e[K" * 4}[build] timed out\n")
    expect(out.flushes).to eq(5) # one per frame plus the timeout message
    expect(watch.slept).to eq([1.0, 1.0, 1.0, 0.5]) # never sleeps past the deadline
  end

  it "prints one clean line per change on a pipe, skipping identical frames" do
    File.write(file, record_line(stage_record))
    watch, out = driven(interval: 1.0, timeout: 3.5)
    expect(watch.run).to eq(124)
    expect(out.string).to eq("[build] [██████░░░░░░░░░░░░░░] 30% · pipeline os · stage 12/40 rpm · 5m12s\n" \
                             "[build] timed out\n")
    expect(out.flushes).to eq(2)
    expect(watch.slept).to eq([1.0, 1.0, 1.0, 0.5])
  end

  it "keeps printing the waiting line with the cycling spinner while the file is missing" do
    watch, out = driven(interval: 1.0, timeout: 2.0)
    expect(watch.run).to eq(124)
    expect(out.string).to eq("[build] [⠋] waiting for progress file\n" \
                             "[build] [⠙] waiting for progress file\n" \
                             "[build] timed out\n")
    expect(out.flushes).to eq(3)
    expect(watch.slept).to eq([1.0, 1.0])
  end

  it "treats a record without an event key as progress, not a result" do
    File.write(file, record_line("phase" => "build", "elapsed_s" => 1))
    watch, out = driven(interval: 1.0, timeout: 2.0)
    expect(watch.run).to eq(124)
    expect(out.string).to eq("[build] [⠋] · phase build · 0m01s\n" \
                             "[build] [⠙] · phase build · 0m01s\n" \
                             "[build] timed out\n")
    expect(out.flushes).to eq(3)
    expect(watch.slept).to eq([1.0, 1.0])
  end

  it "returns the result exit code and prints one final frame on a TTY" do
    File.write(file, record_line(failed_result))
    watch, out = driven(interval: 1.0, timeout: 5.0, tty: true)
    expect(watch.run).to eq(3)
    expect(out.string).to eq("\r[build] FAILED exit 3 · 0m03s\e[K\n")
    expect(out.flushes).to eq(1)
    expect(watch.slept).to eq([])
  end

  it "returns zero for a result record without an exit code" do
    File.write(file, record_line("event" => "result", "status" => "FINISHED", "elapsed_s" => 0))
    watch, out = driven(interval: 1.0, timeout: 5.0)
    expect(watch.run).to eq(0)
    expect(out.string).to eq("[build] FINISHED exit  · 0m00s\n")
    expect(out.flushes).to eq(1)
  end

  it "accepts a nil timeout at construction" do
    expect { described_class.new(file, interval: 1.0, timeout: nil, stdout: WatchSpecHelpers::SpyOut.new) }
      .not_to raise_error
  end

  it "polls forever on a nil timeout, sleeping the full interval every tick" do
    File.write(file, record_line(stage_record))
    watch, out = driven(interval: 1.0, timeout: nil, result_after: 2, result: failed_result)
    expect(watch.run).to eq(3) # the result record, not TIMEOUT_EXIT, ends the poll
    expect(watch.slept).to eq([1.0, 1.0]) # a nil deadline caps no sleep
    expect(out.string).to eq("[build] [██████░░░░░░░░░░░░░░] 30% · pipeline os · stage 12/40 rpm · 5m12s\n" \
                             "[build] FAILED exit 3 · 0m03s\n")
    expect(out.flushes).to eq(2)
  end

  it "never times out on a nil timeout while the file is missing" do
    watch, out = driven(interval: 1.0, timeout: nil, result_after: 3, result: failed_result)
    expect(watch.run).to eq(3) # no 124 after three deadline-free ticks
    expect(watch.slept).to eq([1.0, 1.0, 1.0])
    expect(out.string).to eq("[build] [⠋] waiting for progress file\n" \
                             "[build] [⠙] waiting for progress file\n" \
                             "[build] [⠹] waiting for progress file\n" \
                             "[build] FAILED exit 3 · 0m03s\n")
    expect(out.flushes).to eq(4)
  end

  it "times out against the real monotonic clock while the file is missing" do
    missing = File.join(@dir, "absent.progress.jsonl")
    out = WatchSpecHelpers::SpyOut.new
    code = described_class.new(missing, interval: 0.05, timeout: 0.2, stdout: out).run
    expect(code).to eq(124)
    expect(out.string).to start_with("[build] [⠋] waiting for progress file\n")
    expect(out.string).to end_with("[build] timed out\n")
    expect(out.flushes).to be >= 3
  end
end
