# frozen_string_literal: true

RSpec.describe OsbuildProgress::Writer do
  around do |example|
    Dir.mktmpdir("writer-spec") do |dir|
      @dir = dir
      example.run
    end
  end

  let(:path) { File.join(@dir, "logs", "a.progress.jsonl") }
  let(:link) { File.join(@dir, "logs", "current.progress.jsonl") }

  it "creates the directory and writes one JSON line per record with mode 0644" do
    old = File.umask(0)
    writer = described_class.open(path)
    writer.write("event" => "log").write("event" => "result")
    writer.close
    expect(File.readlines(path).map { |l| JSON.parse(l)["event"] }).to eq(%w[log result])
    expect(File.stat(path).mode & 0o777).to eq(0o644)
  ensure
    File.umask(old)
  end

  it "refuses a symlink at the progress file path" do
    victim = File.join(@dir, "victim.txt")
    File.write(victim, "untouched")
    FileUtils.mkdir_p(File.dirname(path))
    File.symlink(victim, path)
    expect { described_class.open(path) }.to raise_error(OsbuildProgress::Error, /symlink/)
    expect(File.read(victim)).to eq("untouched")
  end

  it "replaces a planted link without writing through it" do
    victim = File.join(@dir, "victim.txt")
    File.write(victim, "untouched")
    FileUtils.mkdir_p(File.dirname(link))
    File.symlink(victim, link)
    described_class.open(path, link: link).write("event" => "log").close
    expect(File.readlink(link)).to eq(path)
    expect(File.read(victim)).to eq("untouched")
    expect(Dir.glob("#{link}.tmp*")).to be_empty
  end

  it "raises when the directory cannot be created" do
    blocker = File.join(@dir, "blocker")
    File.write(blocker, "")
    expect { described_class.open(File.join(blocker, "x", "a.jsonl")) }.to raise_error(OsbuildProgress::Error)
  end

  it "appends to an existing file without creating one" do
    expect { described_class.open(path, create: false) }.to raise_error(OsbuildProgress::Error)
  end

  describe "with create: false" do
    before { FileUtils.mkdir_p(File.dirname(path)) }

    it "neither creates the file nor its directory" do
      nested = File.join(@dir, "missing", "a.jsonl")
      expect { described_class.open(nested, create: false) }
        .to raise_error(OsbuildProgress::Error, /\Acannot open #{Regexp.escape(nested)}: No such file or directory/)
      expect(Dir.exist?(File.dirname(nested))).to be(false)
      expect { described_class.open(path, create: false) }.to raise_error(OsbuildProgress::Error)
      expect(File.exist?(path)).to be(false)
    end

    it "appends after the existing records and forces mode 0644" do
      File.write(path, %({"event":"log"}\n))
      File.chmod(0o666, path)
      described_class.open(path, create: false).write("event" => "result").close
      expect(File.readlines(path).map { |l| JSON.parse(l)["event"] }).to eq(%w[log result])
      expect(File.stat(path).mode & 0o777).to eq(0o644)
    end
  end

  it "creates the file and its directory by default when built directly" do
    described_class.new(path).write("event" => "log").close
    expect(File.read(path)).to eq(%({"event":"log"}\n))
  end

  it "creates a missing directory with mode 0755" do
    old = File.umask(0)
    described_class.open(path).close
    expect(File.stat(File.dirname(path)).mode & 0o777).to eq(0o755)
  ensure
    File.umask(old)
  end

  it "names the path and the cause when the directory cannot be created" do
    target = File.join(@dir, "blocker", "x", "a.jsonl")
    File.write(File.join(@dir, "blocker"), "")
    expect { described_class.open(target) }
      .to raise_error(OsbuildProgress::Error, /\Acannot create the directory of #{Regexp.escape(target)}: File exists/)
  end

  it "names the symlinked path it refuses" do
    FileUtils.mkdir_p(File.dirname(path))
    File.symlink(File.join(@dir, "victim.txt"), path)
    expect { described_class.open(path) }
      .to raise_error(OsbuildProgress::Error, "#{path} is a symlink; refusing to write through it")
  end

  it "flushes each record before close" do
    writer = described_class.open(path)
    writer.write("event" => "log")
    expect(File.read(path)).to eq(%({"event":"log"}\n))
    writer.close
  end

  it "closes the file, and closing twice is harmless" do
    writer = described_class.open(path)
    writer.close
    expect { writer.close }.not_to raise_error
    expect { writer.write("event" => "log") }.to raise_error(IOError)
  end

  it "refuses and closes a path that is not a regular file" do
    opened = []
    allow(File).to receive(:new).and_wrap_original do |original, *args|
      original.call(*args).tap { |io| opened << io }
    end
    expect { described_class.open(File::NULL, create: false) }
      .to raise_error(OsbuildProgress::Error, "#{File::NULL} is not a regular file")
    expect(opened.size).to eq(1)
    expect(opened).to all(be_closed)
  end

  it "creates the file with mode 0644 from the start, not only after the chmod" do
    old = File.umask(0)
    modes = []
    allow(File).to receive(:new).and_wrap_original do |original, *args|
      original.call(*args).tap { |io| modes << (io.stat.mode & 0o777) }
    end
    described_class.open(path).close
    expect(modes).to eq([0o644])
  ensure
    File.umask(old)
  end

  it "writes the UTF-8 bytes of each record even when Ruby would transcode text-mode IO" do
    with_transcoding_defaults { described_class.open(path).write("message" => "café ⏱").close }
    expect(File.binread(path)).to eq(%({"message":"café ⏱"}\n).b)
  end

  describe "link replacement" do
    let(:writer) { described_class.open(path) }

    after { writer.close }

    it "names the temporary link with the pid and a 32-bit random number in hex" do
      temps = []
      allow(writer).to receive(:rand).with(0xffffffff).and_return(0xbeef)
      allow(File).to receive(:symlink).and_wrap_original do |original, target, temp|
        temps << temp
        original.call(target, temp)
      end
      writer.swap_link(link)
      expect(temps).to eq(["#{link}.tmp#{Process.pid}.beef"])
    end

    it "uses a fresh temporary name next to the link carrying the pid" do
      temps = []
      allow(File).to receive(:symlink).and_wrap_original do |original, target, temp|
        temps << temp
        original.call(target, temp)
      end
      2.times { writer.swap_link(link) }
      expect(temps).to all(start_with("#{link}.tmp#{Process.pid}."))
      expect(temps.uniq.size).to eq(2)
    end

    it "removes the temporary link and names the cause when the rename fails" do
      FileUtils.mkdir_p(File.join(link, "occupied"))
      expect { writer.swap_link(link) }
        .to raise_error(OsbuildProgress::Error, /\Acannot replace link #{Regexp.escape(link)}: Is a directory/)
      expect(Dir.glob("#{link}.tmp*")).to be_empty
    end
  end
end
