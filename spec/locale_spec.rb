# frozen_string_literal: true

require "open3"
require "rbconfig"
require "shellwords"

# Build hosts can run the module and the CLI under become or cron with the
# POSIX locale, where Ruby's default external encoding is US-ASCII. These
# examples run both as subprocesses with LC_ALL=C and LANG=C.
RSpec.describe "locale independence under LC_ALL=C" do
  let(:c_locale) { { "LC_ALL" => "C", "LANG" => "C", "LANGUAGE" => nil, "LC_CTYPE" => nil } }
  let(:exe) { File.join(ROOT, "gems/osbuild_progress/exe/osbuild-progress-parse") }
  let(:module_path) { File.join(ROOT, "roles/osbuild/library/osbuild_image_build") }
  let(:stub_path) { File.join(ROOT, "features/support/stubs/image_builder_stub") }

  around do |example|
    Dir.mktmpdir("locale-spec") do |dir|
      @dir = dir
      example.run
    end
  end

  def utf8(bytes)
    bytes.dup.force_encoding(Encoding::UTF_8)
  end

  def run_c(*argv, stdin: "", env: {})
    out, err, status = Open3.capture3(c_locale.merge(env), RbConfig.ruby, *argv, stdin_data: stdin, chdir: @dir,
                                                                                 binmode: true)
    [utf8(out), utf8(err), status.exitstatus]
  end

  def records(path)
    File.readlines(path, mode: "rb").map { |line| JSON.parse(utf8(line)) }
  end

  it "runs the subprocesses with a US-ASCII default external encoding" do
    out, = run_c("-e", "print Encoding.default_external")
    expect(out).to eq("US-ASCII")
  end

  describe "osbuild-progress-parse" do
    let(:file) { File.join(@dir, "manual-1700000000.progress.jsonl") }
    let(:input) { fixture_lines("success.log").map { |l| "#{l}\n" }.join }

    it "passes non-ASCII output through, writes UTF-8 records, appends the result and prints the poll line" do
      out, err, code = run_c(exe, "--file", file, "--cwd", @dir, "--defer-result", stdin: input)
      expect(code).to eq(0), err
      expect(out.b).to eq(input.b)
      expect(records(file).map { |r| r["message"] }).to include(a_string_including("⏱"))

      _, err, code = run_c(exe, "--file", file, "--result", "0", "--cwd", @dir)
      expect(code).to eq(0), err
      expect(records(file).last.values_at("status", "exit_code")).to eq(["FINISHED", 0])

      out, _, code = run_c(exe, "--poll-line", file)
      expect(code).to eq(0)
      expect(out).to match(/\A\[build\] FINISHED exit 0 · \d+m\d{2}s\n\z/)
    end
  end

  describe "the osbuild_image_build module" do
    let(:argv_log) { File.join(@dir, "argv.log") }
    let(:output_dir) { FileUtils.mkdir_p(File.join(@dir, "out")).first }
    let(:progress_file) { File.join(@dir, "logs", "fixture-ok-1700000000.progress.jsonl") }
    let(:repo) { "https://a.example/répo" }

    before do
      bin = FileUtils.mkdir_p(File.join(@dir, "bin")).first
      File.write(File.join(bin, "image-builder"),
                 "#!/bin/sh\nRUBYOPT= exec #{RbConfig.ruby.shellescape} #{stub_path.shellescape} \"$@\"\n")
      File.chmod(0o755, File.join(bin, "image-builder"))
    end

    it "reads UTF-8 parameters and returns UTF-8 tails and records" do
      args_file = File.join(@dir, "args.json")
      File.write(args_file, JSON.generate("image_type" => "qcow2", "distro" => "fedora-43",
                                          "blueprint" => "fixture-ok.toml", "output_dir" => output_dir,
                                          "progress_file" => progress_file, "extra_repos" => [repo]))
      env = { "PATH" => "#{@dir}/bin:#{ENV.fetch('PATH')}", "STUB_FIXTURE_DIR" => FixtureHelpers::FIXTURE_DIR,
              "STUB_REPLAY" => "success", "STUB_ARGV_LOG" => argv_log }
      out, err, code = run_c(module_path, args_file, env: env)
      expect(code).to eq(0), "#{out}\n#{err}"
      result = JSON.parse(out)
      expect(result.values_at("status", "exit_code")).to eq(["FINISHED", 0])
      expect(result["cmd"]).to include(repo)
      expect(result["stdout_tail"]).to include("⏱")
      expect(records(progress_file).size).to eq(1700)
    end
  end
end
