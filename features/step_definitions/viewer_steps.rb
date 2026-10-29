# frozen_string_literal: true

def default_inventory
  {
    "all" => {
      "children" => {
        "builder" => {
          "hosts" => {
            "gir" => { "ansible_connection" => "local", "ansible_host" => "192.168.41.10" },
            "tinybot" => { "ansible_host" => "192.168.41.11" }
          }
        }
      }
    }
  }
end

def write_inventory(data)
  File.write(inventory_path, YAML.dump(data))
end

def ensure_inventory
  write_inventory(default_inventory) unless File.exist?(inventory_path)
end

def panels_for(list)
  ensure_inventory
  names = quoted_list(list)
  build_viewer(host: names.size == 1 ? names.first : nil, file: @viewer_file)
  expect(@viewer.panels.keys).to eq(names)
end

def module_run_records(fixture)
  header = OsbuildProgress::Record.header(blueprint: "#{fixture == 'success' ? 'fixture-ok' : 'fixture-fail'}.toml",
                                          distro: "fedora-43", image_type: "qcow2")
  parser = OsbuildProgress::Parser.new(cwd: output_dir)
  [header, *fixture_lines(fixture).filter_map { |l| parser.feed(l) }]
end

def quit?(command)
  command.is_a?(Bubbletea::QuitCommand)
end

def capture_terminal
  out = StringIO.new
  err = StringIO.new
  saved = [$stdout, $stderr]
  $stdout = out
  $stderr = err
  yield
  out.string + err.string
ensure
  $stdout, $stderr = saved
end

Given(/^an inventory file with:$/) do |text|
  File.write(inventory_path, text)
end

Given(/^an inventory file with host "(\w+)" at ansible_host "([^"]*)"$/) do |name, address|
  write_inventory("all" => { "children" => { "builder" => { "hosts" => { name => { "ansible_host" => address } } } } })
end

Given(/^the inventory host "(\w+)" has ansible_host "([^"]*)"$/) do |name, address|
  data = YAML.safe_load_file(inventory_path)
  data.dig("all", "children", "builder", "hosts", name)["ansible_host"] = address
  write_inventory(data)
end

Then(/^the Gemfile declares ((?:"[^"]*"(?:, | and )?)+)$/) do |list|
  gemfile = File.read(File.join(ROOT, "Gemfile"))
  quoted_list(list).each { |name| expect(gemfile).to match(/^gem "#{Regexp.escape(name)}"/) }
end

When(/^the viewer model is built with no HOST$/) do
  build_viewer
end

When(/^the viewer model is built with HOST "(\w+)"$/) do |host|
  build_viewer(host: host)
end

When(/^the viewer model is built with HOST "(\w+)" and --file (.+)$/) do |host, path|
  path = path[1..-2] if path.start_with?('"') && path.end_with?('"')
  build_viewer(host: host, file: path)
end

Then(/^it has (\d+) panels? titled ((?:"[^"]*"(?:, | and )?)+)(?: in that order)?$/) do |count, list|
  expect(@viewer.panels.size).to eq(count.to_i)
  expect(@viewer.panels.keys).to eq(quoted_list(list))
end

Then(/^the source for "(\w+)" reads the local file "([^"]*)"$/) do |host, path|
  source = @viewer.source(host)
  expect(source).to be_a(OsbuildProgressViewer::LocalSource)
  expect(source.path).to eq(path)
end

Then(/^the source for "(\w+)" spawns no process$/) do |host|
  expect(@viewer.source(host).argv).to be_nil
  expect(@viewer.source(host).spawned?).to be(false)
end

Then(/^the source for "(\w+)" spawns the argv:$/) do |host, table|
  @source = @viewer.source(host)
  expect(@source.argv).to eq(table.raw.flatten)
end

Then(/^the source is spawned without a shell$/) do
  expect(@source.argv).to be_an(Array)
  expect(@source.argv.size).to be > 1
  expect(@source.argv.first).to eq("ssh")
end

Then(/^the remote command string the ssh argv carries, split by a POSIX shell, is exactly:$/) do |table|
  argv = @viewer.source("tinybot").argv
  remote = argv[(argv.index("--") + 2)..].join(" ")
  expect(Shellwords.split(remote)).to eq(table.raw.flatten)
end

Then(/^the argv for "(\w+)" does not contain "([^"]*)"$/) do |host, element|
  expect(@viewer.source(host).argv).not_to include(element)
end

Then(/^the argv for "(\w+)" contains "([^"]*)"$/) do |host, element|
  expect(@viewer.source(host).argv).to include(element)
end

Then(/^no ssh process was spawned for "(\w+)"$/) do |host|
  expect(@viewer.source(host).spawned?).to be(false)
end

Given(/^the viewer model has panels? ((?:"[^"]*"(?:, | and )?)+)$/) do |list|
  panels_for(list)
end

Given(/^the viewer model has panel "(\w+)" reading a path that does not exist$/) do |name|
  @viewer_file = File.join(@scratch, "missing", "current.progress.jsonl")
  panels_for(%("#{name}"))
end

Given(/^the viewer model was built with --exit-on-done and has panels ((?:"[^"]*"(?:, | and )?)+)$/) do |list|
  ensure_inventory
  build_viewer(exit_on_done: true)
  expect(@viewer.panels.keys).to eq(quoted_list(list))
end

When(/^panel "(\w+)" receives the records from the module run of fixture "([^"]*)" up to the (\d+)(?:st|nd|rd|th) "stage" record and (\d+) log lines after it$/) do |name, fixture, nth, extra|
  records = module_run_records(fixture)
  stage_index = records.each_index.select { |i| records[i]["event"] == "stage" }.fetch(nth.to_i - 1)
  after = records[(stage_index + 1)..].select { |r| r["event"] == "log" }.first(extra.to_i)
  last = records.index(after.last)
  @fed = records[0..last]
  @fed.each { |r| feed_panel(name, r) }
end

When(/^panel "(\w+)" receives a "stage" record with step (\d+) and total (\d+)$/) do |name, step, total|
  feed_panel(name, record("event" => "stage", "phase" => "build", "pipeline" => "os", "stage" => "org.osbuild.rpm",
                          "step" => step.to_i, "total" => total.to_i, "elapsed_s" => 30))
end

When(/^panel "(\w+)" receives a "result" record with status "(\w+)" and exit_code (\d+)$/) do |name, status, code|
  feed_panel(name, record("event" => "result", "phase" => "build", "elapsed_s" => 90, "status" => status,
                          "exit_code" => code.to_i, "image_path" => nil))
end

When(/^panel "(\w+)" receives a header record for blueprint "([^"]*)"$/) do |name, blueprint|
  feed_panel(name, OsbuildProgress::Record.header(blueprint: "#{blueprint}.toml", distro: "fedora-43",
                                                  image_type: "qcow2"))
end

When(/^panel "(\w+)" receives a "log" record whose message is (".*")$/) do |name, message|
  @message = unquote(message)
  feed_panel(name, record("event" => "log", "phase" => "build", "elapsed_s" => 3, "message" => @message))
end

When(/^panel "(\w+)" receives a raw line of (\d+) "A" characters$/) do |name, count|
  @before = @viewer.panel(name).view
  @error = nil
  begin
    viewer_update(OsbuildProgressViewer::LineMessage.new(host: name, line: "A" * count.to_i))
  rescue StandardError => e
    @error = e
  end
end

When(/^panel "(\w+)" receives the raw line (".*")$/) do |name, line|
  @before = @viewer.panel(name).view
  @error = nil
  begin
    viewer_update(OsbuildProgressViewer::LineMessage.new(host: name, line: unquote(line)))
  rescue StandardError => e
    @error = e
  end
end

Then(/^the "(\w+)" panel keeps its previous state$/) do |name|
  expect(@viewer.panel(name).view).to eq(@before)
end

When(/^the "(\w+)" source reports "([^"]*)" with exit status (\d+)$/) do |name, text, status|
  @terminal = capture_terminal do
    viewer_update(OsbuildProgressViewer::SourceErrorMessage.new(host: name, text: text, status: status.to_i))
  end
end

Then(/^no prompt was written to the terminal$/) do
  expect(@terminal).to eq("")
end

When(/^the viewer model ticks$/) do
  viewer_update(OsbuildProgressViewer::TickMessage.new)
end

When(/^the viewer model receives the key "(\w)"$/) do |key|
  viewer_update(Bubbletea::KeyMessage.new(key_type: Bubbletea::KeyMessage::KEY_RUNES, runes: [key.ord], name: key))
end

Then(/^the model returns a quit command$/) do
  expect(quit?(@last_command)).to be(true)
end

Then(/^the model has not returned a quit command$/) do
  expect(quit?(@last_command)).to be(false)
end

Then(/^the "(\w+)" panel view does not contain "([^"]*)"$/) do |name, text|
  expect(panel_text(name)).not_to include(text)
end

Then(/^the "(\w+)" panel view source contains no ESC or BEL bytes from the message$/) do |name|
  raw = @viewer.panel(name).view
  expect(raw).not_to include("]0;owned")
  expect(raw).not_to include("\a")
  expect(raw).not_to include("\e[2J")
  expect(raw.scan(/\e[^\[]/)).to be_empty
end

Then(/^the "(\w+)" panel progress bar is (\d+) percent filled$/) do |name, percent|
  bar = panel_text(name)[/[█░]+/]
  filled = bar.count("█").fdiv(bar.length) * 100
  expect(filled).to be_within(3).of(percent.to_i)
  expect(panel_text(name)).to include("#{percent}%")
end

Then(/^the "(\w+)" panel view (contains|shows) (.+)$/) do |name, _verb, rest|
  text = panel_text(name)
  case rest
  when /\A"([^"]*)" as the phase\z/
    expect(text).to match(/phase:\s+#{Regexp.escape(Regexp.last_match(1))}\b/)
  when /\A"([^"]*)" and "([^"]*)" with a spinner frame\z/
    pipeline = Regexp.last_match(1)
    stage = Regexp.last_match(2)
    line = text.lines.find { |l| l.include?(stage) }
    expect(line).to include(pipeline)
    expect(Bubbles::Spinners::DEFAULT[:frames].any? { |f| line.include?(" #{f} ") }).to be(true)
  when /\Aa progress bar for step (\d+)\z/
    expect(text).to match(/step #{Regexp.last_match(1)}\b.*[█░]{10,}/)
  when /\Aan elapsed time in "<m>m<ss>s" form\z/
    expect(text).to match(/elapsed: \d+m\d{2}s/)
  when /\Aexactly the last (\d+) log messages\z/
    width = OsbuildProgressViewer::Panel::LOG_WIDTH
    messages = @fed.select { |r| r["event"] == "log" }.map { |r| OsbuildProgressViewer::Sanitizer.call(r["message"])[0, width] }
    expect(@viewer.panel(name).logs).to eq(messages.last(Regexp.last_match(1).to_i))
    messages.last(Regexp.last_match(1).to_i).each { |m| expect(text).to include(m[0, 60]) }
  when /\Aa "(\w+)" banner with text "(\w+)"\z/
    code = { "green" => "42", "red" => "41" }.fetch(Regexp.last_match(1))
    expect(@viewer.panel(name).view).to match(/\e\[[0-9;]*;#{code}m #{Regexp.last_match(2)}\b/)
  else
    quoted_list(rest).each { |needle| expect(text).to include(needle) }
  end
end

Given(/^`ssh` on PATH is a stub that sleeps forever$/) do
  @ssh_pids = File.join(@scratch, "ssh.pids")
  write_executable("ssh", "#!/bin/sh\necho $$ >> #{@ssh_pids.shellescape}\nexec sleep 100000\n")
end

When(/^I run `([^`]*)` in a pseudo-terminal and press "(\w)" after (\d+) seconds?$/) do |command, key, seconds|
  run_in_pty(viewer_command(command), press: key, after: seconds.to_f, timeout: 3.0)
end

When(/^I run `([^`]*)` in a pseudo-terminal$/) do |command|
  run_in_pty(viewer_command(command.gsub("<that file>", @progress_file_for_viewer)), timeout: 10.0)
end

Then(/^the process exits with status (\d+) within (\d+) seconds$/) do |code, seconds|
  expect(@pty_status).to eq(code.to_i), @pty_output.to_s[-2000..]
  expect(@pty_seconds).to be <= seconds.to_f
end

Then(/^the process exits within (\d+) seconds$/) do |seconds|
  expect(@pty_status).not_to be_nil, @pty_output.to_s[-2000..]
  expect(@pty_seconds).to be <= seconds.to_f
end

Then(/^no stub ssh process started by the viewer is still running$/) do
  pids = File.exist?(@ssh_pids) ? File.readlines(@ssh_pids).map(&:to_i) : []
  expect(pids).not_to be_empty
  expect(pids.select { |pid| alive?(pid) }).to be_empty
end

Then(/^the terminal output does not contain "([^"]*)" or "([^"]*)" or "([^"]*)"$/) do |*words|
  words.each { |w| expect(@pty_output).not_to include(w) }
end

Given(/^a progress file written by the module run of fixture "([^"]*)"$/) do |fixture|
  @stub_env = (@stub_env || {}).merge("STUB_REPLAY" => fixture)
  run_module
  @progress_file_for_viewer = module_args["progress_file"]
  expect(json_lines(@progress_file_for_viewer).last["event"]).to eq("result")
end
