# frozen_string_literal: true

require "shellwords"
require "osbuild_progress_viewer/cli"

RSpec.describe OsbuildProgressViewer::Model do
  around do |example|
    Dir.mktmpdir("viewer-spec") do |dir|
      @dir = dir
      example.run
    end
  end

  let(:inventory_data) do
    { "all" => { "children" => { "builder" => { "hosts" => {
      "gir" => { "ansible_connection" => "local", "ansible_host" => "192.168.41.10" },
      "tinybot" => { "ansible_host" => "192.168.41.11" }
    } } } } }
  end
  let(:inventory) { OsbuildProgressViewer::Inventory.new(inventory_data) }
  let(:log) { File.join(@dir, ".cache/osbuild-progress/viewer.log") }

  def build(**options)
    described_class.build(inventory: inventory, home: @dir, **options)
  end

  def line(model, host, record)
    model.update(OsbuildProgressViewer::LineMessage.new(host: host, line: JSON.generate(record)))
  end

  def record(attrs)
    OsbuildProgress::Record.build(event: attrs.fetch("event"), elapsed_s: attrs.fetch("elapsed_s", 0),
                                  message: attrs["message"],
                                  context: { phase: attrs["phase"], pipeline: attrs["pipeline"],
                                             stage: attrs["stage"], step: attrs["step"], total: attrs["total"] })
                           .merge(attrs.slice("status", "exit_code", "image_path"))
  end

  def text(model, host)
    model.panel(host).view.gsub(%r{\e\[[0-9;?]*[ -/]*[@-~]}, "")
  end

  it "builds one panel per builder host in inventory order" do
    expect(build.panels.keys).to eq(%w[gir tinybot])
    expect(build(host: "tinybot").panels.keys).to eq(["tinybot"])
  end

  it "reads local hosts from a file and follows remote hosts with ssh" do
    model = build
    expect(model.source("gir")).to be_a(OsbuildProgressViewer::LocalSource)
    expect(model.source("tinybot").argv).to eq(["ssh", "-o", "BatchMode=yes", "--", "192.168.41.11", "tail", "-n",
                                                "+1", "-F", "/var/tmp/osbuild-logs/current.progress.jsonl"])
  end

  it "shell-quotes the remote path" do
    model = build(host: "tinybot", file: "/tmp/x.progress.jsonl; touch /tmp/pwned")
    argv = model.source("tinybot").argv
    expect(Shellwords.split(argv[5..].join(" ")).last).to eq("/tmp/x.progress.jsonl; touch /tmp/pwned")
  end

  it "refuses an option-like ansible_host" do
    inventory_data["all"]["children"]["builder"]["hosts"]["tinybot"]["ansible_host"] = "-oProxyCommand=x"
    model = build
    expect(model.source("tinybot").spawned?).to be(false)
    expect(text(model, "tinybot")).to include("invalid ansible_host")
  end

  it "renders header, phase, stage, bar, elapsed time and the last 5 log lines" do
    model = build
    line(model, "gir", OsbuildProgress::Record.header(blueprint: "fixture-ok.toml", distro: "fedora-43",
                                                      image_type: "qcow2"))
    7.times { |i| line(model, "gir", record("event" => "log", "message" => "log #{i}", "phase" => "build")) }
    line(model, "gir", record("event" => "stage", "phase" => "build", "pipeline" => "os",
                              "stage" => "org.osbuild.rpm", "step" => 10, "total" => 40, "elapsed_s" => 65))
    view = text(model, "gir")
    expect(view).to include("fixture-ok · fedora-43 · qcow2", "phase: build", "os · org.osbuild.rpm",
                            "step 10/40", "25%", "elapsed: 1m05s")
    expect(model.panel("gir").logs).to eq(["log 2", "log 3", "log 4", "log 5", "log 6"])
  end

  it "draws an indeterminate bar when the total is unknown" do
    model = build
    line(model, "gir", record("event" => "stage", "pipeline" => "os", "stage" => "org.osbuild.rpm", "step" => 4))
    expect(text(model, "gir")).to match(/step 4 [░█]+/)
  end

  it "shows green and red result banners" do
    model = build
    line(model, "gir", record("event" => "result", "status" => "FINISHED", "exit_code" => 0))
    line(model, "tinybot", record("event" => "result", "status" => "FAILED", "exit_code" => 1))
    expect(model.panel("gir").view).to match(/\e\[[0-9;]*42m FINISHED/)
    expect(model.panel("tinybot").view).to match(/\e\[[0-9;]*41m FAILED/)
  end

  it "shows a source error in one panel, logs it and keeps running" do
    model = build
    _, command = model.update(OsbuildProgressViewer::SourceErrorMessage.new(host: "tinybot", text: "connection closed",
                                                                            status: 255))
    expect(command).not_to be_a(Bubbletea::QuitCommand)
    expect(text(model, "tinybot")).to include("connection closed")
    expect(text(model, "gir")).not_to include("connection closed")
    expect(File.read(log)).to include("tinybot", "connection closed")
  end

  it "shows a waiting state for a missing local file on tick" do
    model = build(host: "gir", file: File.join(@dir, "missing.jsonl"))
    _, command = model.update(OsbuildProgressViewer::TickMessage.new)
    expect(text(model, "gir")).to include("waiting for")
    expect(command).not_to be_a(Bubbletea::QuitCommand)
  end

  it "reads new complete lines from a local file on tick" do
    path = File.join(@dir, "p.jsonl")
    File.write(path, "#{JSON.generate(record('event' => 'phase', 'phase' => 'manifest'))}\n{\"event\":")
    model = build(host: "gir", file: path)
    model.update(OsbuildProgressViewer::TickMessage.new)
    expect(text(model, "gir")).to include("phase: manifest")
  end

  it "skips and logs malformed and oversized lines" do
    model = build
    before = model.panel("tinybot").view
    ["not json", '{"event":"stage","step":"x"}', "[1,2,3]", "A" * 1_048_576].each do |raw|
      model.update(OsbuildProgressViewer::LineMessage.new(host: "tinybot", line: raw))
    end
    expect(model.panel("tinybot").view).to eq(before)
    expect(File.read(log)).to include("tinybot", "line too long", "malformed")
  end

  it "strips terminal escapes from remote text" do
    model = build
    line(model, "tinybot", record("event" => "log", "message" => "ok \e]0;owned\a\e[2J done"))
    expect(model.panel("tinybot").view).not_to include("\a", "\e[2J", "]0;owned")
    expect(text(model, "tinybot")).to include("ok", "done")
  end

  it "quits on q" do
    key = Bubbletea::KeyMessage.new(key_type: Bubbletea::KeyMessage::KEY_RUNES, runes: ["q".ord], name: "q")
    expect(build.update(key).last).to be_a(Bubbletea::QuitCommand)
  end

  def header(blueprint)
    OsbuildProgress::Record.header(blueprint: "#{blueprint}.toml", distro: "fedora-43", image_type: "qcow2")
  end

  it "clears the previous build's header, logs and result when a new header arrives" do
    model = build
    line(model, "gir", header("fixture-fail"))
    line(model, "gir", record("event" => "log", "message" => "missing packages"))
    line(model, "gir", record("event" => "result", "status" => "FAILED", "exit_code" => 1))
    line(model, "gir", header("fixture-ok"))
    expect(model.panel("gir")).not_to be_done
    expect(model.panel("gir").logs).to eq([])
    expect(text(model, "gir")).to include("fixture-ok")
    expect(text(model, "gir")).not_to include("fixture-fail", "FAILED", "missing packages")
  end

  it "does not quit with --exit-on-done on a result from a previous build" do
    model = build(exit_on_done: true)
    line(model, "gir", header("fixture-fail"))
    line(model, "gir", record("event" => "result", "status" => "FAILED", "exit_code" => 1))
    line(model, "gir", header("fixture-ok"))
    _, command = line(model, "tinybot", record("event" => "result", "status" => "FINISHED", "exit_code" => 0))
    expect(command).not_to be_a(Bubbletea::QuitCommand)
  end

  it "quits with --exit-on-done once every panel has a result" do
    model = build(exit_on_done: true)
    _, first = line(model, "gir", record("event" => "result", "status" => "FINISHED", "exit_code" => 0))
    expect(first).not_to be_a(Bubbletea::QuitCommand)
    _, second = line(model, "tinybot", record("event" => "result", "status" => "FAILED", "exit_code" => 1))
    expect(second).to be_a(Bubbletea::QuitCommand)
  end
end

RSpec.describe OsbuildProgressViewer::CLI do
  it "rejects an unknown host before the TUI starts" do
    err = StringIO.new
    code = described_class.new(["nosuchhost"], stderr: err).run
    expect(code).to eq(2)
    expect(err.string).to include("nosuchhost", "builder")
  end

  it "documents its arguments in --help" do
    out = StringIO.new
    expect(described_class.new(["--help"], stdout: out).run).to eq(0)
    expect(out.string).to include("[HOST]", "--file PATH", "--exit-on-done")
  end
end
