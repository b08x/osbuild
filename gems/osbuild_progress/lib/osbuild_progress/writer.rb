# frozen_string_literal: true

require "fileutils"

module OsbuildProgress
  # Appends ProgressRecords to a JSON Lines file, one flushed line per record.
  #
  # The file is opened with O_NOFOLLOW, in binary mode (records are UTF-8
  # bytes whatever the locale), and forced to mode 0644. The optional
  # link is replaced atomically: a temporary symlink renamed over the old one,
  # so a pre-planted link is replaced, never written through.
  class Writer
    MODE = 0o644
    FLAGS = File::WRONLY | File::APPEND | File::NOFOLLOW

    attr_reader :path

    # Opens (creating when needed) +path+ and points +link+ at it.
    def self.open(path, link: nil, create: true)
      writer = new(path, create: create)
      writer.swap_link(link) if link
      writer
    end

    def initialize(path, create: true)
      @path = path
      ensure_directory if create
      @io = open_file(create)
    end

    def write(record)
      @io.write("#{JSON.generate(record)}\n")
      self
    end

    def close
      @io.close unless @io.closed?
    end

    def swap_link(link)
      temp = "#{link}.tmp#{Process.pid}.#{rand(0xffffffff).to_s(16)}"
      File.symlink(@path, temp)
      File.rename(temp, link)
    rescue SystemCallError => e
      FileUtils.rm_f(temp) if temp
      raise Error, "cannot replace link #{link}: #{e.message}"
    end

    private

    def ensure_directory
      FileUtils.mkdir_p(File.dirname(@path), mode: 0o755)
    rescue SystemCallError => e
      raise Error, "cannot create the directory of #{@path}: #{e.message}"
    end

    def open_file(create)
      io = regular_file(File.new(@path, create ? FLAGS | File::CREAT : FLAGS, MODE))
      io.chmod(MODE)
      io.binmode
      io.sync = true
      io
    rescue Errno::ELOOP
      raise Error, "#{@path} is a symlink; refusing to write through it"
    rescue SystemCallError => e
      raise Error, "cannot open #{@path}: #{e.message}"
    end

    def regular_file(io)
      return io if io.stat.file?

      io.close
      raise Error, "#{@path} is not a regular file"
    end
  end
end
