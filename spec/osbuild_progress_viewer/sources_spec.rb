# frozen_string_literal: true

require "osbuild_progress_viewer/cli"

RSpec.describe OsbuildProgressViewer::SshSource do
  subject(:source) { described_class.new(host: "remote", address: "remote.example", path: "/var/tmp/p.jsonl") }

  def with_command(script)
    allow(source).to receive(:argv).and_return(["/bin/sh", "-c", script])
    source.start
  end

  def poll_until(limit = 5)
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + limit
    messages = []
    until messages.any?(OsbuildProgressViewer::SourceErrorMessage) ||
          Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline
      messages.concat(source.poll)
      Thread.pass
    end
    messages
  end

  it "queues stdout lines and reports the last stderr line with the exit status" do
    with_command("echo one; echo two; echo 'first problem' >&2; echo 'last problem' >&2; exit 3")
    messages = poll_until
    lines = messages.grep(OsbuildProgressViewer::LineMessage).map(&:line)
    error = messages.grep(OsbuildProgressViewer::SourceErrorMessage).first
    expect(lines).to eq(%w[one two])
    expect([error.host, error.text, error.status]).to eq(["remote", "last problem", 3])
  end

  it "reports a generic error when the command exits without stderr" do
    with_command("exit 255")
    error = poll_until.grep(OsbuildProgressViewer::SourceErrorMessage).first
    expect([error.text, error.status]).to eq(["ssh exited", 255])
  end

  it "terminates the running process group on stop" do
    with_command("sleep 30")
    expect(source.spawned?).to be(true)
    expect(source.stop).to be(source)
    error = poll_until.grep(OsbuildProgressViewer::SourceErrorMessage).first
    expect(error.status).to be_nil
  end

  it "stops quietly when nothing was started or the process is gone" do
    expect(source.stop).to be(source)
    with_command("exit 0")
    poll_until
    expect(source.stop).to be(source)
  end
end

RSpec.describe OsbuildProgressViewer::InvalidSource do
  it "reports its reason once" do
    source = described_class.new(host: "bad", reason: "invalid ansible_host")
    expect(source.poll.map(&:text)).to eq(["invalid ansible_host"])
    expect(source.poll).to be_empty
  end
end
