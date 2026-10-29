# frozen_string_literal: true

require "fileutils"
require "json"
require "open3"
require "pty"
require "rbconfig"
require "shellwords"
require "timeout"
require "tmpdir"
require "yaml"

# The test process reads fixtures, progress files and subprocess output as
# UTF-8 whatever the locale. Subprocesses (the module, the CLI, the stub,
# ansible-playbook) keep the caller's locale.
Encoding.default_external = Encoding::UTF_8

ROOT = File.expand_path("../..", __dir__)
$LOAD_PATH.unshift(File.join(ROOT, "gems/osbuild_progress/lib"))
require "osbuild_progress"
require_relative "../../lib/osbuild_progress_viewer/cli"

FIXTURE_DIR = File.join(ROOT, "spec/fixtures/image_builder")
MODULE_PATH = File.join(ROOT, "roles/osbuild/library/osbuild_image_build")
PARSE_EXE = File.join(ROOT, "gems/osbuild_progress/exe/osbuild-progress-parse")
STUB_SCRIPT = File.join(__dir__, "stubs/image_builder_stub")
PLAYBOOK_DIR = File.join(__dir__, "playbooks")
ANSI = %r{\e\[[0-9;?]*[ -/]*[@-~]|\e\][^\a]*\a}

# Helpers shared by every step file.
module OsbuildWorld
  attr_reader :scratch

  def fixture_lines(name)
    File.readlines(File.join(FIXTURE_DIR, "#{name.sub(/\.log\z/, '')}.log"), chomp: true).map { |l| l[30..] || "" }
  end

  def stripped_fixture(name)
    fixture_lines(name).map { |l| "#{l}\n" }.join
  end

  def expand(text)
    text.to_s.gsub("<scratch>", @scratch).gsub("<log_dir>", log_dir).gsub("<output_dir>", output_dir)
        .gsub("<osbuild_log_dir>", log_dir)
        .gsub("<osbuild_output_filename>", playbook_vars["osbuild_output_filename"])
  end

  def log_dir
    @log_dir ||= FileUtils.mkdir_p(File.join(@scratch, "logs")).first
  end

  def output_dir
    @output_dir ||= FileUtils.mkdir_p(File.join(@scratch, "out")).first
  end

  def bin_dir
    @bin_dir ||= FileUtils.mkdir_p(File.join(@scratch, "bin")).first
  end

  def argv_log
    File.join(@scratch, "stub-argv.log")
  end

  def write_executable(name, body)
    path = File.join(bin_dir, name)
    File.write(path, body)
    File.chmod(0o755, path)
    path
  end

  def install_stubs
    write_executable("image-builder", "#!/bin/sh\nRUBYOPT= exec #{RbConfig.ruby.shellescape} " \
                                      "#{STUB_SCRIPT.shellescape} \"$@\"\n")
    write_executable("osbuild-progress-parse", "#!/bin/sh\nexec #{RbConfig.ruby.shellescape} " \
                                               "#{PARSE_EXE.shellescape} \"$@\"\n")
  end

  def stub_env
    @stub_env ||= {}
    {
      "PATH" => "#{bin_dir}:#{ENV.fetch('PATH')}",
      "STUB_FIXTURE_DIR" => FIXTURE_DIR,
      "STUB_ARGV_LOG" => argv_log
    }.merge(@stub_env)
  end

  def stub_invocations
    return [] unless File.exist?(argv_log)

    File.readlines(argv_log, chomp: true).reject(&:empty?).map { |l| JSON.parse(l) }
  end

  def stub_pids
    path = "#{argv_log}.pids"
    File.exist?(path) ? File.readlines(path).map(&:to_i) : []
  end

  def alive?(pid)
    Process.kill(0, pid)
    !File.read("/proc/#{pid}/stat").split[2].eql?("Z")
  rescue Errno::ESRCH, Errno::ENOENT
    false
  end

  def run_command(command, chdir: ROOT, env: {}, stdin: "")
    @stdout, @stderr, status = Open3.capture3(env, command, chdir: chdir, stdin_data: stdin)
    @status = status.exitstatus
  end

  # --- module -------------------------------------------------------------

  def run_module(check_mode: false)
    args = module_args.merge("_ansible_check_mode" => check_mode)
    args_file = File.join(@scratch, "module-args.json")
    File.write(args_file, JSON.generate(args))
    @module_stdout, @module_stderr, status = Open3.capture3(stub_env, RbConfig.ruby, MODULE_PATH, args_file,
                                                            chdir: @scratch)
    @module_status = status.exitstatus
    @module_result = JSON.parse(@module_stdout)
  end

  # --- playbooks ----------------------------------------------------------

  def playbook_vars
    @playbook_vars ||= {
      "ansible_connection" => "local",
      "ansible_become" => false,
      "ansible_ruby_interpreter" => RbConfig.ruby,
      "ansible_python_interpreter" => "auto_silent",
      "osbuild_blueprint_name" => "fixture-ok",
      "osbuild_image_type" => "qcow2",
      "osbuild_distro" => "fedora-43",
      "osbuild_arch" => "x86_64",
      "osbuild_output_dir" => output_dir,
      "osbuild_log_dir" => log_dir,
      "osbuild_build_timeout" => 120,
      "osbuild_progress_interval" => 1,
      "osbuild_keep_logs" => true,
      "osbuild_extra_repo_urls" => [],
      "osbuild_image_size" => "",
      "osbuild_output_filename" => "fixture-image.qcow2",
      "osbuild_verbose" => false
    }
  end

  def playbook_command(playbook, extra = {}, flags = [])
    vars_file = File.join(@scratch, "vars-#{rand(1_000_000)}.json")
    File.write(vars_file, JSON.generate(playbook_vars.merge(extra)))
    ["ansible-playbook", "-i", "localhost,", "-e", "@#{vars_file}", *flags, File.join(PLAYBOOK_DIR, playbook)]
  end

  def ansible_env
    stub_env.merge(
      "ANSIBLE_STDOUT_CALLBACK" => "json",
      "ANSIBLE_INVENTORY_ENABLED" => "host_list,yaml,ini",
      "ANSIBLE_NOCOLOR" => "1",
      "ANSIBLE_RETRY_FILES_ENABLED" => "0",
      "ANSIBLE_ASYNC_DIR" => File.join(@scratch, "async"),
      "ANSIBLE_LOCAL_TEMP" => FileUtils.mkdir_p(File.join(@scratch, "ansible-local")).first,
      "ANSIBLE_REMOTE_TEMP" => FileUtils.mkdir_p(File.join(@scratch, "ansible-remote")).first
    )
  end

  def run_playbook(playbook, extra = {}, flags = [])
    started = Time.now
    out, err, status = Open3.capture3(ansible_env, *playbook_command(playbook, extra, flags), chdir: ROOT)
    @playbook_seconds = Time.now - started
    record_playbook(out, err, status.exitstatus)
  end

  def record_playbook(out, err, code)
    @playbook_stdout = out
    @playbook_stderr = err
    @playbook_status = code
    @playbook_json = begin
      JSON.parse(out[out.index("{")..])
    rescue StandardError
      {}
    end
  end

  def run_build(fixture, extra = {}, flags = [])
    @stub_env = (@stub_env || {}).merge("STUB_REPLAY" => fixture)
    run_playbook("build.yml", extra, flags)
  end

  def playbook_task_results
    (@playbook_json["plays"] || []).flat_map { |play| play["tasks"] || [] }.map do |task|
      [task.dig("task", "name"), (task["hosts"] || {}).values.first || {}]
    end
  end

  def debug_messages
    playbook_task_results.filter_map { |_name, result| result["msg"] if result["msg"].is_a?(String) }
  end

  def build_lines
    debug_messages.select { |m| m.start_with?("[build] ") }
  end

  def all_strings(node = @playbook_json, out = [])
    case node
    when Hash then node.each_value { |v| all_strings(v, out) }
    when Array then node.each { |v| all_strings(v, out) }
    when String then out << node
    end
    out
  end

  def playbook_text
    [@playbook_stdout, @playbook_stderr, *all_strings].join("\n")
  end

  def progress_files
    Dir.glob(File.join(log_dir, "*.progress.jsonl")).reject { |f| File.basename(f) == "current.progress.jsonl" }
  end

  def json_lines(path)
    File.readlines(path, chomp: true).reject(&:empty?).map { |l| JSON.parse(l) }
  end

  def link_target(link)
    File.expand_path(File.readlink(link), File.dirname(link))
  end

  # --- parser -------------------------------------------------------------

  def parse_lines(lines, exit_code: nil, cwd: @build_cwd || @scratch)
    parser = OsbuildProgress::Parser.new(cwd: cwd)
    records = lines.filter_map { |l| parser.feed(l) }
    @parser = parser
    @records = records + [parser.finish(exit_code: exit_code)]
  end

  def coerce(value)
    case value
    when "null" then nil
    when "true" then true
    when "false" then false
    when /\A-?\d+\z/ then value.to_i
    when /\A-?\d+\.\d+\z/ then value.to_f
    else expand(value)
    end
  end

  def unquote(text)
    body = text.strip.delete_prefix('"').delete_suffix('"')
    body.gsub(/\\x([0-9a-fA-F]{2})|\\(["\\nea])/) do
      next Regexp.last_match(1).hex.chr if Regexp.last_match(1)

      { '"' => '"', "\\" => "\\", "n" => "\n", "e" => "\e", "a" => "\a" }.fetch(Regexp.last_match(2))
    end
  end

  # --- viewer -------------------------------------------------------------

  def viewer_home
    @viewer_home ||= FileUtils.mkdir_p(File.join(@scratch, "home")).first
  end

  def viewer_log
    File.join(viewer_home, ".cache/osbuild-progress/viewer.log")
  end

  def inventory_path
    File.join(@scratch, "hosts.yml")
  end

  def build_viewer(host: nil, file: nil, exit_on_done: false)
    inventory = OsbuildProgressViewer::Inventory.load(inventory_path)
    @viewer = OsbuildProgressViewer::Model.build(inventory: inventory, host: host, file: file,
                                                 exit_on_done: exit_on_done, home: viewer_home)
    @last_command = nil
    @viewer
  end

  def viewer_update(message)
    @viewer, @last_command = @viewer.update(message)
  end

  def panel_text(name)
    @viewer.panel(name).view.gsub(ANSI, "")
  end

  def strip_ansi(text)
    text.gsub(ANSI, "")
  end

  def record(attrs)
    OsbuildProgress::Record.build(event: attrs.fetch("event", "log"), elapsed_s: attrs.fetch("elapsed_s", 0),
                                  message: attrs["message"],
                                  context: { phase: attrs["phase"], pipeline: attrs["pipeline"], stage: attrs["stage"],
                                             step: attrs["step"], total: attrs["total"] })
                           .merge(attrs.slice("status", "exit_code", "image_path"))
  end

  def feed_panel(name, rec)
    viewer_update(OsbuildProgressViewer::LineMessage.new(host: name, line: JSON.generate(rec)))
  end

  def run_in_pty(command, env: {}, press: nil, after: 1.0, timeout: 3.0)
    output = +""
    reader, writer, pid = PTY.spawn(viewer_env.merge(env), *command, chdir: ROOT)
    @pty_pids = (@pty_pids || []) << pid
    pump = Thread.new do
      loop { output << reader.readpartial(4096) }
    rescue Errno::EIO, IOError
      nil
    end
    started = Time.now
    if press
      sleep(0.05) until !output.empty? || Time.now - started > 10
      sleep([after - (Time.now - started), 0].max)
      writer.write(press)
    end
    pressed = Time.now
    status = wait_pid(pid, timeout)
    @pty_seconds = Time.now - pressed
    pump.join(1)
    @pty_output = output
    @pty_status = status
  end

  def wait_pid(pid, timeout)
    deadline = Time.now + timeout
    loop do
      _, status = Process.waitpid2(pid, Process::WNOHANG)
      return status.exitstatus if status
      return nil if Time.now > deadline

      sleep 0.05
    end
  end

  def viewer_env
    {
      "HOME" => viewer_home,
      "RBENV_ROOT" => ENV.fetch("RBENV_ROOT", File.expand_path("~/.rbenv")),
      "PATH" => "#{bin_dir}:#{ENV.fetch('PATH')}",
      "TERM" => "xterm-256color"
    }
  end

  def viewer_command(text)
    words = Shellwords.split(text)
    words.insert(3, "--inventory", inventory_path) if File.exist?(inventory_path) && words[0, 2] == %w[bundle exec]
    words.map { |w| expand(w) }
  end
end

World(OsbuildWorld)

Before do
  @scratch = File.realpath(Dir.mktmpdir("osbuild-cuke-"))
  install_stubs
end

After do
  (@background || []).each do |pid|
    Process.kill("TERM", pid)
    Process.wait(pid)
  rescue Errno::ESRCH, Errno::ECHILD
    nil
  end
  (@pty_pids || []).each do |pid|
    Process.kill("KILL", pid)
    Process.wait(pid)
  rescue Errno::ESRCH, Errno::ECHILD
    nil
  end
  @watcher&.kill
  @viewer&.stop
  FileUtils.chmod(0o755, @read_only_dir) if @read_only_dir
  File.umask(@saved_umask) if @saved_umask
  FileUtils.rm_rf(@scratch) if @scratch
end
