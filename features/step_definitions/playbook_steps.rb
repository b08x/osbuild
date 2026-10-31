# frozen_string_literal: true

ELAPSED = '\d+m\d{2}s|\d+h\d{2}m\d{2}s'
SPINNER = "[⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏]"
BAR = /\[[█░]{#{OsbuildProgress::PollLine::BAR_WIDTH}}\] \d+%/
WATCH_TASK = "Watch the build progress until the job finishes"
POLL_FORMATS = [
  %r{\A\[build\] #{BAR} · pipeline \S+ · stage \d+/\d+ \S+ · (?:#{ELAPSED})\z},
  /\A\[build\] \[#{SPINNER}\] · pipeline \S+ · stage \d+ \S+ · (?:#{ELAPSED})\z/,
  /\A\[build\] \[#{SPINNER}\] · phase \S+ · (?:#{ELAPSED})\z/,
  /\A\[build\] (?:FINISHED|FAILED) exit -?\d+ · (?:#{ELAPSED})\z/,
  /\A\[build\] \[#{SPINNER}\] waiting for progress file\z/
].freeze

def add_stub_env(values)
  @stub_env = (@stub_env || {}).merge(values)
end

def add_pause(line, seconds)
  pauses = [@stub_env&.fetch("STUB_PAUSES", nil), "#{line}:#{seconds}"].compact.join(",")
  add_stub_env("STUB_PAUSES" => pauses)
end

def current_link
  File.join(log_dir, "current.progress.jsonl")
end

def poller_lines
  # Role tasks are reported as "osbuild : Watch the build progress ...".
  result = playbook_task_results.find { |name, _result| name.to_s.end_with?(WATCH_TASK) }&.last || {}
  (result["stdout_lines"] || []).select { |line| line.start_with?("[build] ") }
end

def epoch_of(path)
  File.basename(path)[/-(\d{10})\.progress\.jsonl\z/, 1].to_i
end

def write_last_line(line)
  earlier = { "ts" => "2026-10-29T03:00:00-04:00", "event" => "log", "phase" => nil, "pipeline" => nil,
              "stage" => nil, "step" => nil, "total" => nil, "elapsed_s" => 0, "message" => "header" }
  target = File.join(log_dir, "fixture-ok-1700000000.progress.jsonl")
  File.write(target, "#{JSON.generate(earlier)}\n#{line}\n")
  File.symlink(target, current_link) unless File.symlink?(current_link)
end

def task_hash(path, module_name)
  tasks = YAML.safe_load_file(File.join(ROOT, path))
  flat = tasks.flat_map { |t| [t, *(t["block"] || []), *(t["rescue"] || [])] }
  flat.find { |t| t.key?(module_name) }
end

Given(/^(osbuild_\w+) is (.+)$/) do |var, value|
  playbook_vars[var] = YAML.safe_load(value)
end

When(/^I run the build playbook against the stub replaying "([^"]*)"$/) do |fixture|
  run_build(fixture)
end

When(/^I run the build playbook in check mode against the stub replaying "([^"]*)"$/) do |fixture|
  run_build(fixture, {}, ["--check"])
end

Then(/^no task in the playbook failed, rescued or not$/) do
  failed = playbook_task_results.select { |_name, result| result["failed"] }
  expect(failed.map(&:first)).to eq([]), failed.map { |name, result| "#{name}: #{result['msg']}" }.join("\n")
end

Then(/^the stub image-builder was not run$/) do
  expect(stub_invocations).to be_empty
end

Then(/^osbuild_log_dir contains no "([^"]*)" file$/) do |glob|
  expect(Dir.glob(File.join(log_dir, glob))).to be_empty
end

When(/^I start the build playbook against the stub replaying "([^"]*)" in the background$/) do |fixture|
  add_stub_env("STUB_REPLAY" => fixture)
  pid = Process.spawn(ansible_env, *playbook_command("build.yml"), chdir: ROOT, out: File::NULL, err: File::NULL)
  (@background ||= []) << pid
  deadline = Time.now + 60
  sleep 0.1 until stub_invocations.any? || Time.now > deadline
end

When(/^I wait (\d+) seconds$/) do |seconds|
  sleep seconds.to_i
end

When(/^I wait until the epoch changes$/) do
  start = Time.now.to_i
  sleep 0.1 while Time.now.to_i == start
end

Given(/^the stub pauses for (\d+) seconds after replaying line (\d+) of "([^"]*)"$/) do |seconds, line, _fixture|
  add_pause(line, seconds)
end

Given(/^the stub pauses for (\d+) seconds after replaying the line "org.osbuild.rpm: <hash> \{" that starts pipeline "(\w+)"$/) do |seconds, pipeline|
  lines = fixture_lines("success")
  start = lines.index { |l| l.start_with?("Pipeline #{pipeline}: ") }
  offset = lines[start..].index { |l| l.match?(/\Aorg\.osbuild\.rpm: [0-9a-f]{64} \{\z/) }
  add_pause(start + offset + 1, seconds)
end

Given(/^the stub sleeps (\d+) milliseconds between replayed lines for the first (\d+) lines of "([^"]*)"$/) do |ms, count, _f|
  add_stub_env("STUB_LINE_DELAY" => "#{ms.to_i / 1000.0}:#{count}")
end

Given(/^the stub sleeps (\d+) seconds before its first line$/) do |seconds|
  add_pause(0, seconds)
end

Given(/^the stub sleeps (\d+) seconds after its first line$/) do |seconds|
  add_pause(1, seconds)
end

Given(/^the module creates the progress file only when the first record is written$/) do
  # The module opens the progress file when it writes its header record, after
  # validation; until then the poll line reports "waiting for progress file".
  expect(OsbuildProgress::PollLine.for_file(File.join(log_dir, "absent.progress.jsonl")))
    .to eq(OsbuildProgress::PollLine::WAITING)
end

Given(/^the stub writes "([^"]*)" into the image file it reports$/) do |content|
  add_stub_env("STUB_IMAGE_CONTENT" => content)
end

Given(/^osbuild_output_dir contains "([^"]*)" with an mtime 1 hour in the future$/) do |name|
  path = File.join(output_dir, name)
  File.write(path, "decoy")
  File.utime(Time.now + 3600, Time.now + 3600, path)
end

Then(/^the playbook exits with status (\d+)$/) do |code|
  expect(@playbook_status).to eq(code.to_i), "#{@playbook_stdout[-4000..]}\n#{@playbook_stderr[-2000..]}"
end

Then(/^the playbook exits with a non-zero status$/) do
  expect(@playbook_status).not_to eq(0)
end

Then(/^the playbook exits with a non-zero status within (\d+) seconds$/) do |seconds|
  expect(@playbook_status).not_to eq(0)
  expect(@playbook_seconds).to be <= seconds.to_i
end

Then(/^the playbook output contains "([^"]*)"$/) do |text|
  expect(playbook_text).to include(text)
end

Then(/^the poller printed at least (\d+) progress lines$/) do |count|
  expect(poller_lines.size).to be >= count.to_i
end

Then(/^every progress line matches one of the poll-line formats$/) do
  poller_lines.each { |line| expect(POLL_FORMATS.any? { |f| f.match?(line) }).to be(true), line }
end

Then(/^the last progress line is "\[build\] (\w+) exit (\d+) · <elapsed>"$/) do |status, code|
  expect(poller_lines.last).to match(/\A\[build\] #{status} exit #{code} · (?:#{ELAPSED})\z/)
end

Then(/^the poller printed a line matching "(.*)"$/) do |pattern|
  regex = Regexp.new(pattern)
  expect(poller_lines.any? { |line| regex.match?(line) }).to be(true), poller_lines.inspect
end

Then(/^no poll task reported a failure$/) do
  poll_tasks = [WATCH_TASK, "Check the image-builder job", "Wait for the image-builder job to finish"]
  failed = playbook_task_results.select do |name, result|
    poll_tasks.any? { |task| name.to_s.end_with?(task) } && result["failed"]
  end
  expect(failed.map(&:first)).to eq([])
end

Then(/^no stub image-builder process is still running$/) do
  sleep 0.5
  expect(stub_pids).not_to be_empty
  expect(stub_pids.select { |pid| alive?(pid) }).to be_empty
end

Then(/^osbuild_log_dir contains a file matching "([^"]*)" containing "([^"]*)"$/) do |glob, text|
  files = Dir.glob(File.join(log_dir, glob))
  expect(files.any? { |f| File.read(f).include?(text) }).to be(true)
end

Then(/^osbuild_log_dir contains exactly (\d+) files? matching "([^"]*)"$/) do |count, glob|
  @reports = Dir.glob(File.join(log_dir, glob))
  expect(@reports.size).to eq(count.to_i)
end

Then(/^osbuild_log_dir contains (\d+) files matching "([^"]*)"$/) do |count, glob|
  @matched = Dir.glob(File.join(log_dir, glob)).reject { |f| File.symlink?(f) }
  expect(@matched.size).to eq(count.to_i)
end

Then(/^osbuild_log_dir contains exactly (\d+) file matching "([^"]*)-<epoch>.progress.jsonl" where <epoch> is 10 digits$/) do |count, name|
  @matched = Dir.children(log_dir).grep(/\A#{Regexp.escape(name)}-\d{10}\.progress\.jsonl\z/)
  expect(@matched.size).to eq(count.to_i)
end

Then(/^"current.progress.jsonl" in osbuild_log_dir is a symlink to that file$/) do
  expect(link_target(current_link)).to eq(File.join(log_dir, @matched.first))
end

Then(/^"current.progress.jsonl" points to the file with the larger epoch$/) do
  expect(link_target(current_link)).to eq(@matched.max_by { |f| epoch_of(f) })
end

Then(/^the earlier file still ends with a "result" record with status "([^"]*)"$/) do |status|
  earlier = @matched.min_by { |f| epoch_of(f) }
  expect(json_lines(earlier).last.slice("event", "status")).to eq("event" => "result", "status" => status)
end

Then(/^"current.progress.jsonl" contains at least (\d+) complete JSON lines$/) do |count|
  data = File.read(current_link)
  @complete = data.split("\n").first(data.count("\n"))
  expect(@complete.size).to be >= count.to_i
end

Then(/^every line in it parses as a JSON object$/) do
  @complete.each { |line| expect(JSON.parse(line)).to be_a(Hash) }
end

Then(/^the last line of "current.progress.jsonl" is a JSON object with:$/) do |table|
  @last = json_lines(current_link).last
  table.raw.each { |key, value| expect(@last[key]).to eq(coerce(value)) }
end

Then(/^it has the key "([^"]*)"$/) do |key|
  expect(@last).to have_key(key)
end

Given(/^the process umask is (\d+)$/) do |mask|
  @saved_umask = File.umask(mask.to_s.to_i(8))
end

Then(/^the progress file has mode (\d+)$/) do |mode|
  expect(File.stat(progress_files.first).mode & 0o7777).to eq(mode.to_s.to_i(8))
end

Then(/^the progress file is not group-writable or world-writable$/) do
  expect(File.stat(progress_files.first).mode & 0o022).to eq(0)
end

Given(/^"current.progress.jsonl" in osbuild_log_dir is a symlink to "([^"]*)"$/) do |victim|
  File.symlink(File.join(@scratch, victim), current_link)
end

Then(/^"current.progress.jsonl" is a symlink to the new progress file in osbuild_log_dir$/) do
  expect(File.symlink?(current_link)).to be(true)
  expect(link_target(current_link)).to eq(progress_files.first)
end

Then(/^no file named like "([^"]*)" remains in osbuild_log_dir$/) do |glob|
  expect(Dir.glob(File.join(log_dir, glob))).to be_empty
end

Given(/^"current.progress.jsonl" in osbuild_log_dir is a symlink to an earlier progress file$/) do
  earlier = File.join(log_dir, "fixture-ok-1000000000.progress.jsonl")
  File.write(earlier, "")
  File.symlink(earlier, current_link)
end

Given(/^a watcher calls readlink on "current.progress.jsonl" every (\d+) milliseconds$/) do |ms|
  @missing = 0
  @watcher = Thread.new do
    loop do
      File.readlink(current_link)
    rescue Errno::ENOENT
      @missing += 1
    ensure
      sleep(ms.to_i / 1000.0)
    end
  end
end

Then(/^the watcher never observed "current.progress.jsonl" missing$/) do
  @watcher.kill
  expect(@missing).to eq(0)
  expect(link_target(current_link)).not_to end_with("1000000000.progress.jsonl")
end

Then(/^the task in "([^"]+)" that calls "([^"]+)" has (.+)$/) do |path, module_name, expectations|
  task = task_hash(path, module_name)
  quoted_list(expectations).each do |pair|
    key, value = pair.split(": ", 2)
    expect(task[key].to_s).to eq(value)
  end
end

Then(/^"([^"]+)" waits for the job with "([^"]+)" until finished$/) do |path, module_name|
  task = task_hash(path, module_name)
  expect(task).not_to be_nil, "#{path} has no #{module_name} task"
  expect(task.dig(module_name, "jid")).to include("_osbuild_build_job.ansible_job_id")
  expect(task["until"]).to include("_osbuild_build_poll.finished")
end

Then(/^"([^"]+)" directs the operator to "([^"]+)"$/) do |path, text|
  tasks = YAML.safe_load_file(File.join(ROOT, path))
  debug_msgs = tasks.filter_map { |t| t.dig("ansible.builtin.debug", "msg") }
  expect(debug_msgs.any? { |m| m.to_s.include?(text) }).to be(true)
end

Then(/^"([^"]+)" runs the inline poller with "--watch", "--interval" and "--timeout"$/) do |path|
  tasks = YAML.safe_load_file(File.join(ROOT, path))
  task = tasks.find { |t| t.dig("ansible.builtin.command", "argv")&.first == "osbuild-progress-parse" }
  expect(task).not_to be_nil, "#{path} has no osbuild-progress-parse watch task"
  argv = task.dig("ansible.builtin.command", "argv")
  expect(argv).to include("--watch", "--interval", "--timeout")
  expect(argv[argv.index("--watch") + 1]).to include("current.progress.jsonl")
  expect(argv[argv.index("--interval") + 1]).to include("osbuild_progress_interval")
  expect(argv[argv.index("--timeout") + 1]).to include("osbuild_build_timeout")
end

Then(/^"([^"]+)" no longer pauses, debugs or includes itself again$/) do |path|
  tasks = YAML.safe_load_file(File.join(ROOT, path))
  keys = tasks.flat_map(&:keys)
  expect(keys.grep(/ansible\.builtin\.(pause|debug|include_tasks)/)).to be_empty
end

Then(/^"([^"]+)" sets "([^"]+)" to (\d+)$/) do |path, var, value|
  expect(YAML.safe_load_file(File.join(ROOT, path))[var]).to eq(value.to_i)
end

Then(/^"([^"]+)" contains no "([^"]+)" task$/) do |path, module_name|
  expect(task_hash(path, module_name)).to be_nil
end

Then(/^that report contains the lines:$/) do |table|
  lines = File.readlines(@reports.first, chomp: true)
  table.raw.flatten.each { |line| expect(lines).to include(line) }
end

Then(/^that report contains "([^"]*)"$/) do |text|
  expect(File.read(@reports.first)).to include(expand(text))
end

Given(/^the last line of current.progress.jsonl is (.+)$/) do |spec|
  line = case spec
         when /\Aa "(\w+)" record with pipeline "([^"]*)" and stage "(.*)"\z/
           JSON.generate(record("event" => Regexp.last_match(1), "phase" => "build", "pipeline" => Regexp.last_match(2),
                                "stage" => expand(Regexp.last_match(3)), "step" => 3, "elapsed_s" => 5))
         when /\A"/ then unquote(spec)
         else spec
         end
  write_last_line(line)
end

When(/^build_poll.yml renders the poll line$/) do
  # A 1-second timeout makes the poller render the prepared record once (and
  # exit 124); the watch task never fails the play, so the poll line is the
  # first "[build] " line the inline poller printed.
  run_playbook("poll_line.yml", "osbuild_progress_interval" => 1, "osbuild_build_timeout" => 1)
  @poll_line = poller_lines.first.to_s
end

Then(/^the poll line is "(.*)"$/) do |line|
  expect(@poll_line).to eq(line)
end

Then(/^the poll line contains "(.*)"$/) do |text|
  expect(@poll_line).to include(expand(text))
end

Then(/^the poll line starts with "([^"]*)"$/) do |prefix|
  expect(@poll_line).to start_with(prefix)
end

Then(/^the poll task does not fail$/) do
  expect(@playbook_status).to eq(0), @playbook_stdout
end
