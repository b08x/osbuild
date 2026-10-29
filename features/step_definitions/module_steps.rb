# frozen_string_literal: true

BASE_MODULE_ARGS = {
  "image_type" => "qcow2",
  "distro" => "fedora-43",
  "blueprint" => "fixture-ok.toml",
  "output_dir" => "<output_dir>",
  "progress_file" => "<log_dir>/fixture-ok-1700000000.progress.jsonl",
  "progress_link" => "<log_dir>/current.progress.jsonl"
}.freeze

def module_args
  @module_args ||= BASE_MODULE_ARGS.transform_values { |v| expand(v) }
end

def module_progress_file
  @module_result&.fetch("progress_file", nil) || module_args["progress_file"]
end

def the_invocation
  invocations = stub_invocations
  expect(invocations.size).to eq(1)
  invocations.first
end

def module_value(key)
  expect(@module_result).to have_key(key)
  @module_result[key]
end

Given(/^the base module args are:$/) do |table|
  @module_args = table.rows_hash.transform_values { |v| expand(v) }
end

Given(/^the module args omit "([^"]*)"$/) do |param|
  module_args.delete(param)
end

Given(/^the module arg "(\w+)" is (.+)$/) do |param, value|
  module_args[param] = JSON.parse(expand(value))
end

Given(/^the module param progress_file is "([^"]*)"$/) do |path|
  module_args["progress_file"] = expand(path)
end

Given(/^that path is a symlink to a file "([^"]*)" containing "([^"]*)"$/) do |victim, content|
  victim_path = File.join(@scratch, victim)
  File.write(victim_path, content)
  File.symlink(victim_path, module_args["progress_file"])
end

Given(/^the progress_file directory does not exist and cannot be created$/) do
  blocker = File.join(@scratch, "blocker")
  File.write(blocker, "a regular file, not a directory")
  module_args["progress_file"] = File.join(blocker, "logs", "fixture-ok-1700000000.progress.jsonl")
end

When(/^I run the osbuild_image_build module( in check mode)? against the stub replaying "([^"]*)"$/) do |check, fixture|
  @stub_env = (@stub_env || {}).merge("STUB_REPLAY" => fixture)
  run_module(check_mode: !check.nil?)
end

Then(/^the module fails$/) do
  expect(@module_status).not_to eq(0)
  expect(@module_result["failed"]).to be(true)
end

Then(/^the module fails with a message containing "([^"]*)"$/) do |text|
  expect(@module_result["failed"]).to be(true)
  expect(@module_result["msg"]).to include(text)
end

Then(/^the stub argv log is empty$/) do
  expect(stub_invocations).to be_empty
end

Then(/^the stub argv log has (\d+) invocations?$/) do |count|
  expect(stub_invocations.size).to eq(count.to_i)
end

Then(/^that argv contains "([^"]*)"$/) do |element|
  expect(the_invocation).to include(element)
end

Then(/^that argv does not contain "([^"]*)"$/) do |element|
  expect(the_invocation).not_to include(element)
end

Then(/^that argv contains the element (".*")$/) do |element|
  expect(the_invocation).to include(expand(JSON.parse(element)))
end

Then(/^the stub argv log has exactly this invocation:$/) do |table|
  expect(stub_invocations).to eq([table.raw.flatten])
end

Then(/^the stub ran with its working directory set to output_dir$/) do
  expect(File.readlines("#{argv_log}.cwd", chomp: true)).to eq([output_dir])
end

Then(/^the module result "cmd" is that argv prefixed with "([^"]*)"$/) do |program|
  expect(module_value("cmd")).to eq([program, *the_invocation])
end

Then(/^the module result "cmd" equals the argv in the stub argv log prefixed with "([^"]*)"$/) do |program|
  expect(module_value("cmd")).to eq([program, *the_invocation])
end

Then(/^the module result "cmd" is a list of strings$/) do
  expect(module_value("cmd")).to all(be_a(String))
end

Then(/^the module result "cmd" is (\[.*\])$/) do |json|
  expect(module_value("cmd")).to eq(JSON.parse(json))
end

Then(/^the module result "changed" is (true|false)$/) do |value|
  expect(module_value("changed")).to eq(value == "true")
end

Then(/^the first line of the progress file is a "(\w+)" record with message "([^"]*)"$/) do |event, message|
  first = json_lines(module_progress_file).first
  expect(first.slice("event", "message")).to eq("event" => event, "message" => message)
end

Then(/^the progress file has (\d+) lines$/) do |count|
  expect(File.readlines(module_progress_file).size).to eq(count.to_i)
end

Then(/^the module result has:$/) do |table|
  table.raw.each { |key, value| expect(module_value(key)).to eq(coerce(value)) }
end

Then(/^the module result has the keys "([^"]*)"$/) do |keys|
  keys.split(", ").each { |key| expect(@module_result).to have_key(key) }
end

Then(/^the module result "duration_s" is a non-negative number$/) do
  expect(module_value("duration_s")).to be_a(Numeric).and(be >= 0)
end

Then(/^the module result "stages" has (\d+) entries, each with keys "([^"]*)"$/) do |count, keys|
  stages = module_value("stages")
  expect(stages.size).to eq(count.to_i)
  stages.each { |s| expect(s.keys.sort).to eq(keys.split(", ").sort) }
end

Then(/^the module result "stages" contains (\{.*\})$/) do |json|
  expect(module_value("stages")).to include(JSON.parse(json))
end

Then(/^the module result "(\w+)" has at most (\d+) lines(?: and ends with "([^"]*)")?$/) do |key, max, ending|
  lines = module_value(key).split("\n")
  expect(lines.size).to be <= max.to_i
  expect(lines.last).to eq(ending) if ending
end

Then(/^the module result "(\w+)" contains "([^"]*)"$/) do |key, text|
  expect(module_value(key)).to include(text)
end

Then(/^the module stdout is a single JSON object$/) do
  expect(JSON.parse(@module_stdout)).to be_a(Hash)
end

Then(/^the module stdout does not contain "([^"]*)" or "([^"]*)"$/) do |first, second|
  expect(@module_stdout).not_to include(first)
  expect(@module_stdout).not_to include(second)
end

Then(/^the module stdout does not contain "([^"]*)" outside the "(\w+)" value$/) do |text, key|
  rest = JSON.parse(@module_stdout).except(key)
  expect(JSON.generate(rest)).not_to include(text)
end

Then(/^no progress file exists in osbuild_log_dir$/) do
  expect(Dir.children(log_dir)).to be_empty
end

Then(/^the module result "progress_file" names a file whose last record has status "([^"]*)" and exit_code (\d+)$/) do |status, code|
  last = json_lines(module_value("progress_file")).last
  expect(last.slice("status", "exit_code")).to eq("status" => status, "exit_code" => code.to_i)
end

Then(/^the file "([^"]+)" starts with the line "([^"]*)"$/) do |path, line|
  @file_text = File.read(File.join(ROOT, path))
  @file_path = File.join(ROOT, path)
  expect(@file_text.lines.first.chomp).to eq(line)
end

Then(/^it contains the line "([^"]*)"$/) do |line|
  expect(@file_text.lines.map(&:chomp)).to include(line)
end

Then(/^it contains `([^`]*)`$/) do |text|
  expect(@file_text).to include(text)
end

Then(/^it defines a class that subclasses AnsibleModule$/) do
  expect(@file_text).to match(/^class \w+ < AnsibleModule$/)
end
