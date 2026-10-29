# frozen_string_literal: true

require "open3"
require "shellwords"

# Live viewer for osbuild progress files (bin/osbuild-progress).
module OsbuildProgressViewer
  HOST_ADDRESS = /\A[A-Za-z0-9][A-Za-z0-9._:\[\]-]*\z/

  # The source for an inventory host: a local file, ssh, or a refusal for an
  # ansible_host that is not a plain host name or address.
  def self.source_for(host, path)
    return LocalSource.new(host: host.name, path: path) if host.local?
    unless host.address.match?(HOST_ADDRESS)
      return InvalidSource.new(host: host.name, reason: "invalid ansible_host #{host.address.inspect}")
    end

    SshSource.new(host: host.name, address: host.address, path: path)
  end

  # Follows a progress file on the controller by polling it.
  class LocalSource
    CHUNK = 262_144

    attr_reader :host, :path

    def initialize(host:, path:)
      @host = host
      @path = path
      @offset = 0
      @inode = nil
      @buffer = +""
    end

    def argv = nil
    def spawned? = false
    def start = self
    def stop = self

    # @returns [Array<Bubbletea::Message>] messages for new complete lines.
    def poll
      stat = File.stat(@path)
      reset(stat) if stat.ino != @inode || stat.size < @offset
      lines_from(read_new).map { |line| LineMessage.new(host: @host, line: line) }
    rescue Errno::ENOENT
      [WaitingMessage.new(host: @host, path: @path)]
    rescue SystemCallError => e
      [SourceErrorMessage.new(host: @host, text: e.message)]
    end

    private

    def reset(stat)
      @inode = stat.ino
      @offset = 0
      @buffer = +""
    end

    def read_new
      File.open(@path, "rb") do |io|
        io.seek(@offset)
        data = io.read(CHUNK) || ""
        @offset += data.bytesize
        data
      end
    end

    def lines_from(data)
      @buffer << data
      *complete, rest = @buffer.split("\n", -1)
      @buffer = rest || +""
      complete
    end
  end

  # Follows a remote progress file with `ssh -o BatchMode=yes -- HOST tail -n +1 -F PATH`.
  class SshSource
    MAX_ERROR_LINES = 20

    attr_reader :host, :address, :path, :pid

    def initialize(host:, address:, path:)
      @host = host
      @address = address
      @path = path
      @queue = Queue.new
      @pid = nil
      @threads = []
    end

    # The remote side joins these words into one shell command, so the path is quoted.
    def argv
      ["ssh", "-o", "BatchMode=yes", "--", @address, "tail", "-n", "+1", "-F", Shellwords.escape(@path)]
    end

    def spawned? = !@pid.nil?

    def start
      stdin, stdout, stderr, wait = Open3.popen3(*argv, pgroup: true)
      stdin.close
      [stdout, stderr].each(&:binmode)
      @pid = wait.pid
      @threads << Thread.new { stdout.each_line(Model::MAX_LINE + 1) { |line| @queue << LineMessage.new(host: @host, line: line.chomp) } }
      @threads << Thread.new { watch(stderr, wait) }
      self
    end

    def poll
      messages = []
      messages << @queue.pop until @queue.empty?
      messages
    end

    def stop
      return self unless @pid

      Process.kill("TERM", -@pid)
      @threads.each { |t| t.join(1) }
      self
    rescue Errno::ESRCH, Errno::EPERM
      self
    end

    private

    def watch(stderr, wait)
      errors = stderr.each_line.first(MAX_ERROR_LINES).map(&:chomp)
      status = wait.value
      text = errors.reject(&:empty?).last || "ssh exited"
      @queue << SourceErrorMessage.new(host: @host, text: text, status: status.exitstatus)
    end
  end

  # A host whose configuration is refused; it spawns nothing.
  class InvalidSource
    attr_reader :host, :reason

    def initialize(host:, reason:)
      @host = host
      @reason = reason
      @reported = false
    end

    def argv = nil
    def spawned? = false
    def start = self
    def stop = self

    def poll
      return [] if @reported

      @reported = true
      [SourceErrorMessage.new(host: @host, text: @reason)]
    end
  end
end
