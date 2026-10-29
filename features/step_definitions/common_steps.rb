# frozen_string_literal: true

def quoted_list(text)
  text.scan(/"([^"]*)"/).flatten
end

def resolve_path(text)
  path = expand(text).sub(%r{\A~/}, "#{viewer_home}/")
  return path if path.start_with?("/")

  ROOT_RELATIVE.any? { |prefix| path.start_with?(prefix) } ? File.join(ROOT, path) : File.join(@scratch, path)
end

ROOT_RELATIVE = %w[roles/ spec/ gems/ features/ README.md Gemfile bin/ lib/ playbooks/].freeze

Given("the directory {string} exists") do |dir|
  expect(File.directory?(File.join(ROOT, dir))).to be(true)
end

Given("a temporary osbuild_log_dir") do
  log_dir
end

Given("a temporary osbuild_output_dir") do
  output_dir
end

Given("the stub image-builder is first on PATH") do
  expect(File.executable?(File.join(bin_dir, "image-builder"))).to be(true)
end

Given("`sudo` on PATH is a stub that runs its arguments unprivileged") do
  write_executable("sudo", "#!/bin/sh\nexec \"$@\"\n")
end

Given(/^a canary path "([^"]*)" that does not exist$/) do |path|
  @canary = expand(path)
  expect(File.exist?(@canary)).to be(false)
end

Then(/^the canary path "([^"]*)" does not exist$/) do |path|
  expect(File.exist?(expand(path))).to be(false)
end

Then(/^"([^"]+)" does not exist$/) do |path|
  expect(File.exist?(resolve_path(path))).to be(false)
end

When(/^I run `([^`]*)`$/) do |command|
  if command.include?("bin/osbuild-progress")
    words = viewer_command(command)
    @stdout, @stderr, status = Open3.capture3(*words, chdir: ROOT)
    @status = status.exitstatus
  elsif command.start_with?("bundle exec cucumber")
    @cucumber_json = File.join(@scratch, "inner-cucumber.json")
    run_command("#{command} --format progress --format json --out #{@cucumber_json.shellescape}")
  else
    run_command(command)
  end
end

When(/^I run `([^`]*)` in "([^"]*)"$/) do |command, dir|
  run_command(command, chdir: File.join(ROOT, dir))
end

Then("the command exits with status {int}") do |code|
  expect(@status).to eq(code), "exit #{@status}\nstdout: #{@stdout.to_s[-3000..]}\nstderr: #{@stderr.to_s[-3000..]}"
end

Then("the command exits with a non-zero status") do
  expect(@status).not_to eq(0)
end

Then(/^`([^`]*)` exits with status (\d+)$/) do |command, code|
  run_command(command)
  expect(@status).to eq(code.to_i), @stderr
end

Then(/^stderr contains "([^"]*)"$/) do |text|
  expect(@stderr).to include(text)
end

Then(/^stdout contains ((?:"[^"]*"(?:, | and )?)+)$/) do |list|
  quoted_list(list).each { |text| expect(@stdout).to include(text) }
end

Given(/^a file "([^"]*)" outside osbuild_log_dir containing "([^"]*)"$/) do |name, content|
  File.write(File.join(@scratch, name), content)
end

Then(/^"([^"]+)" contains exactly "([^"]*)"$/) do |path, content|
  expect(File.read(resolve_path(path))).to eq(content)
end

Then(/^"([^"]+)" contains ((?:"[^"]*"(?:, | and )?)+)$/) do |path, list|
  text = File.read(resolve_path(path))
  quoted_list(list).each { |needle| expect(text).to include(expand(needle)) }
end

Then(/^"([^"]+)" exists$/) do |path|
  expect(File.exist?(resolve_path(path))).to be(true)
end

Then(/^"([^"]+)" is not empty$/) do |path|
  expect(File.size(resolve_path(path))).to be_positive
end

Then(/^"([^"]+)" is a symlink$/) do |path|
  expect(File.symlink?(resolve_path(path))).to be(true)
end

Then(/^"([^"]+)" is a symlink to "([^"]+)"$/) do |link, target|
  link = resolve_path(link)
  expect(File.symlink?(link)).to be(true)
  expect(link_target(link)).to eq(resolve_path(target))
end

Then(/^"([^"]+)" has (\d+) lines$/) do |path, count|
  expect(File.readlines(resolve_path(path)).size).to eq(count.to_i)
end
