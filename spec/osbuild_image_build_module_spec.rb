# frozen_string_literal: true

require "open3"
require "rbconfig"
require "shellwords"

RSpec.describe "osbuild_image_build module" do
  let(:module_path) { File.join(ROOT, "roles/osbuild/library/osbuild_image_build") }
  let(:stub_path) { File.join(ROOT, "features/support/stubs/image_builder_stub") }

  around do |example|
    Dir.mktmpdir("module-spec") do |dir|
      @dir = dir
      bin = FileUtils.mkdir_p(File.join(dir, "bin")).first
      File.write(File.join(bin, "image-builder"),
                 "#!/bin/sh\nRUBYOPT= exec #{RbConfig.ruby.shellescape} #{stub_path.shellescape} \"$@\"\n")
      File.chmod(0o755, File.join(bin, "image-builder"))
      example.run
    end
  end

  let(:argv_log) { File.join(@dir, "argv.log") }
  let(:output_dir) { FileUtils.mkdir_p(File.join(@dir, "out")).first }
  let(:progress_file) { File.join(@dir, "logs", "fixture-ok-1700000000.progress.jsonl") }
  let(:args) do
    { "image_type" => "qcow2", "distro" => "fedora-43", "blueprint" => "fixture-ok.toml", "output_dir" => output_dir,
      "progress_file" => progress_file, "progress_link" => File.join(@dir, "logs", "current.progress.jsonl") }
  end

  def run_module(params, replay: "success")
    args_file = File.join(@dir, "args.json")
    File.write(args_file, JSON.generate(params))
    env = { "PATH" => "#{@dir}/bin:#{ENV.fetch('PATH')}", "STUB_FIXTURE_DIR" => FixtureHelpers::FIXTURE_DIR,
            "STUB_REPLAY" => replay, "STUB_ARGV_LOG" => argv_log }
    out, _err, status = Open3.capture3(env, RbConfig.ruby, module_path, args_file, chdir: @dir)
    [JSON.parse(out), status.exitstatus]
  end

  def invocations
    File.exist?(argv_log) ? File.readlines(argv_log).map { |l| JSON.parse(l) } : []
  end

  it "returns the argv without running image-builder in check mode" do
    result, code = run_module(args.merge("_ansible_check_mode" => true))
    expect(code).to eq(0)
    expect(result).to eq("changed" => false, "cmd" => %w[image-builder build qcow2 --distro fedora-43 --blueprint
                                                         fixture-ok.toml --progress verbose --with-buildlog])
    expect(invocations).to be_empty
  end

  it "fails on a missing required parameter before image-builder starts" do
    result, code = run_module(args.except("distro"))
    expect(code).to eq(1)
    expect(result["msg"]).to include("distro")
    expect(invocations).to be_empty
  end

  it "rejects option-like values" do
    result, = run_module(args.merge("extra_repos" => ["--output-dir=/etc"]))
    expect(result["msg"]).to include("extra_repos")
    expect(invocations).to be_empty
  end

  it "runs image-builder as an argv array and returns the result contract" do
    result, code = run_module(args.merge("extra_repos" => ["https://a.example/repo; touch x"], "image_size" => "20G"))
    expect(code).to eq(0)
    expect(invocations.first).to include("https://a.example/repo; touch x", "20G")
    expect(result.values_at("changed", "status", "exit_code")).to eq([true, "FINISHED", 0])
    expect(result["image_path"]).to eq(File.join(output_dir, "out-ok/fedora-43-generic-qcow2-x86_64.qcow2"))
    expect(result["stages"].size).to eq(22)
    expect(File.readlines(progress_file).size).to eq(1700)
    expect(JSON.parse(File.readlines(progress_file).first)["message"])
      .to eq("build blueprint=fixture-ok distro=fedora-43 image_type=qcow2")
  end

  it "fails with the same fields when image-builder fails" do
    result, code = run_module(args.merge("blueprint" => "fixture-fail.toml"), replay: "failure")
    expect(code).to eq(1)
    expect(result.values_at("failed", "status", "exit_code", "image_path")).to eq([true, "FAILED", 1, nil])
    expect(result["stderr_tail"]).to include("missing packages")
    expect(result["cmd"]).to eq(["image-builder", *invocations.first])
  end

  it "turns a progress file error into fail_json" do
    blocker = File.join(@dir, "blocker")
    File.write(blocker, "")
    result, code = run_module(args.merge("progress_file" => File.join(blocker, "x", "a.progress.jsonl")))
    expect(code).to eq(1)
    expect(result["msg"]).to include("progress_file")
    expect(invocations).to be_empty
  end

  it "resets umask to 0022 before spawning image-builder even when caller umask is 0027" do
    old_umask = File.umask(0o027)
    begin
      result, code = run_module(args)
    ensure
      File.umask(old_umask)
    end
    expect(code).to eq(0)
    expect(File.stat(result["image_path"]).mode & 0o777).to eq(0o644)
  end
end
