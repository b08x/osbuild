# frozen_string_literal: true

def pipe_into_cli(fixture, command)
  words = Shellwords.split(expand(command))
  @stdout, @stderr, status = Open3.capture3(stub_env, *words, stdin_data: stripped_fixture(fixture),
                                                              chdir: @scratch, binmode: true)
  @status = status.exitstatus
end

def render_script(vars)
  @script = File.join(vars.fetch("osbuild_output_dir"), "build-#{vars.fetch('osbuild_blueprint_name').tr('/', '_')}.sh")
  base = {
    "osbuild_output_mode" => "0644", "osbuild_extra_repo_urls" => [], "osbuild_image_size" => "",
    "osbuild_output_filename" => "fixture-image.qcow2", "osbuild_container_tag" => "localhost/fixture:latest",
    "render_dest" => @script
  }
  run_playbook("render_script.yml", base.merge(vars))
  expect(@playbook_status).to eq(0), @playbook_stdout
  @script_text = File.read(@script)
end

def render_vars(overrides = {})
  @render_vars = {
    "osbuild_blueprint_name" => "fixture-ok", "osbuild_output_dir" => output_dir, "osbuild_log_dir" => log_dir
  }.merge(overrides)
end

def script_log_dir
  @render_vars.fetch("osbuild_log_dir")
end

def pipe_command_words
  line = @script_text.lines.find { |l| l.include?("| sudo osbuild-progress-parse") }
  Shellwords.split(line.split("|", 2).last)
end

Then(/^the gemspec "([^"]+)" declares (\d+) runtime dependencies$/) do |path, count|
  spec = Dir.chdir(File.dirname(File.join(ROOT, path))) { Gem::Specification.load(File.basename(path)) }
  expect(spec.runtime_dependencies.size).to eq(count.to_i)
end

When(/^I pipe the prefix-stripped fixture "([^"]*)" into `([^`]*)`$/) do |fixture, command|
  pipe_into_cli(fixture, command)
end

Then(/^its stdout is byte-identical to the prefix-stripped fixture "([^"]*)"$/) do |fixture|
  expect(@stdout.b).to eq(stripped_fixture(fixture).b)
end

Then(/^the records in "([^"]+)" equal the parser records with "ts", "elapsed_s" and "image_path" ignored, except the result record$/) do |path|
  ignored = %w[ts elapsed_s image_path]
  written = json_lines(resolve_path(path)).reject { |r| r["event"] == "result" }.map { |r| r.except(*ignored) }
  expect(written).to eq(non_result_records.map { |r| r.except(*ignored) })
end

Then(/^the last record of "([^"]+)" has event "([^"]*)", status "([^"]*)" and exit_code (\d+)$/) do |path, event, status, code|
  last = json_lines(resolve_path(path)).last
  expect(last.slice("event", "status",
                    "exit_code")).to eq("event" => event, "status" => status, "exit_code" => code.to_i)
end

When(/^I run `osbuild-progress-parse` with empty stdin$/) do
  @stdout, @stderr, status = Open3.capture3(stub_env, "osbuild-progress-parse", stdin_data: "", chdir: @scratch)
  @status = status.exitstatus
end

Given(/^"([^"]+)" is a symlink to a file "([^"]*)" containing "([^"]*)"$/) do |link, victim, content|
  victim_path = File.join(@scratch, victim)
  File.write(victim_path, content)
  File.symlink(victim_path, resolve_path(link))
end

When(%r{^I render "roles/osbuild/templates/image-builder-build.sh.j2" with osbuild_blueprint_name "([^"]*)"$}) do |name|
  render_script(render_vars("osbuild_blueprint_name" => name))
end

When(%r{^I render "roles/osbuild/templates/image-builder-build.sh.j2" with (\w+) set to (".*")$}) do |var, value|
  value = expand(unquote(value))
  FileUtils.mkdir_p(value) if var == "osbuild_log_dir"
  render_script(render_vars(var => value))
end

Given(/^the rendered script for blueprint "([^"]*)" in a temporary output dir$/) do |name|
  render_script(render_vars("osbuild_blueprint_name" => name))
end

Then(/^`bash -n` on the rendered script exits with status (\d+)$/) do |code|
  _out, err, status = Open3.capture3("bash", "-n", @script)
  expect(status.exitstatus).to eq(code.to_i), err
end

Then(/^the rendered script contains "([^"]*)"$/) do |text|
  expect(@script_text).to include(text)
end

Then(/^the rendered script pipes "([^"]*)" with "([^"]*)" into "([^"]*)"$/) do |producer, flag, consumer|
  pipeline = @script_text[/^sudo #{Regexp.escape(producer)}.*?\|[^\n]*/m]
  expect(pipeline).not_to be_nil
  before, after = pipeline.split("|", 2)
  expect(before).to include(flag)
  expect(after.strip).to start_with("sudo #{consumer}")
end

Then(/^the "--file" argument ends with "([^"]*)" under osbuild_log_dir$/) do |suffix|
  words = pipe_command_words
  expect(words[words.index("--file") + 1]).to eq("$progress")
  assignment = @script_text[/^progress=.*$/]
  expanded = Shellwords.split(assignment.sub("progress=", "").gsub("$log_dir", script_log_dir.shellescape)
                                         .gsub("$(date +%s)", "1700000000")).join
  expect(expanded).to start_with("#{script_log_dir}/")
  expect(expanded).to end_with(suffix)
end

Then(/^the "--link" argument is "([^"]*)"$/) do |expected|
  words = pipe_command_words
  expect(words[words.index("--link") + 1]).to eq(expand(expected))
end

When(/^I run the rendered script against the stub replaying "([^"]*)" with SKIP_REPO_PREFLIGHT=1$/) do |fixture|
  # Never reach the real sudo from a test, even when the scenario omits the stub.
  write_executable("sudo", "#!/bin/sh\nexec \"$@\"\n")
  env = stub_env.merge("STUB_REPLAY" => fixture, "SKIP_REPO_PREFLIGHT" => "1")
  @stdout, @stderr, status = Open3.capture3(env, "bash", @script, chdir: @scratch)
  @status = status.exitstatus
end

Then(/^the script exits with status (\d+)$/) do |code|
  expect(@status).to eq(code.to_i), "#{@stdout[-2000..]}\n#{@stderr}"
end

Then(/^a progress file for the run exists in osbuild_log_dir ending with a "result" record with status "([^"]*)"$/) do |status|
  files = Dir.glob(File.join(script_log_dir, "*.progress.jsonl")).reject { |f| File.symlink?(f) }
  expect(files.size).to eq(1)
  last = json_lines(files.first).last
  expect(last.slice("event", "status")).to eq("event" => "result", "status" => status)
end

Then(/^the stub argv log contains the element (".*")$/) do |element|
  expect(stub_invocations.flatten).to include(expand(unquote(element)))
end

Given(/^the log directory is read-only$/) do
  @read_only_dir = script_log_dir
  FileUtils.chmod(0o555, @read_only_dir)
end

Then(/^the script stdout contains the last line image-builder printed for "([^"]*)"$/) do |fixture|
  last = fixture_lines(fixture).reject(&:empty?).last
  expect(@stdout).to include(last)
end
