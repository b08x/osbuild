# frozen_string_literal: true

require "json"
require "logger"
require "fileutils"
require "bubbletea"

module OsbuildProgressViewer
  class Error < StandardError; end

  # Bubble Tea model: one panel and one source per builder host.
  class Model
    include Bubbletea::Model

    DEFAULT_PATH = "/var/tmp/osbuild-logs/current.progress.jsonl"
    MAX_LINE = 65_536
    TICK = 0.25

    attr_reader :panels, :sources, :logger

    # Builds panels and (unstarted) sources from the inventory.
    def self.build(inventory:, host: nil, file: nil, exit_on_done: false, home: Dir.home)
      hosts = host ? [inventory.fetch(host) || raise(Error, "unknown host #{host}")] : inventory.hosts
      sources = hosts.map { |h| OsbuildProgressViewer.source_for(h, file || DEFAULT_PATH) }
      new(sources: sources, exit_on_done: exit_on_done, logger: build_logger(home))
    end

    def self.build_logger(home)
      path = File.join(home, ".cache", "osbuild-progress", "viewer.log")
      FileUtils.mkdir_p(File.dirname(path))
      Logger.new(path)
    end

    def initialize(sources:, logger:, exit_on_done: false)
      @sources = sources
      @panels = sources.to_h { |s| [s.host, Panel.new(s.host)] }
      @logger = logger
      @exit_on_done = exit_on_done
      @logger.info("viewer started hosts=#{@panels.keys.join(',')}")
      sources.grep(InvalidSource).each { |s| handle(SourceErrorMessage.new(host: s.host, text: s.reason)) }
    end

    def panel(name) = @panels.fetch(name)
    def source(name) = @sources.find { |s| s.host == name }

    def start
      @sources.each(&:start)
      self
    end

    def stop
      @sources.each(&:stop)
      self
    end

    def init
      [self, tick]
    end

    def update(message)
      case message
      when Bubbletea::KeyMessage then key(message)
      when TickMessage then drain
      else
        handle(message)
        [self, finished_command]
      end
    end

    def view
      @panels.values.map(&:view).join("\n") << "\nq quits"
    end

    private

    def key(message)
      return [self, nil] unless ["q", "ctrl+c"].include?(message.to_s)

      stop
      [self, Bubbletea.quit]
    end

    def drain
      @sources.each { |s| s.poll.each { |m| handle(m) } }
      @panels.each_value(&:tick)
      [self, finished_command || tick]
    end

    def tick
      Bubbletea.tick(TICK) { TickMessage.new }
    end

    def finished_command
      return nil unless @exit_on_done && @panels.values.all?(&:done?)

      stop
      Bubbletea.quit
    end

    def handle(message)
      case message
      when LineMessage then line(message.host, message.line)
      when SourceErrorMessage then source_error(message)
      when WaitingMessage then @panels[message.host]&.wait_for(message.path)
      end
    end

    def line(host, raw)
      panel = @panels[host] or return
      return @logger.warn("#{host}: line too long (#{raw.bytesize} bytes), discarded") if raw.bytesize > MAX_LINE

      record = parse(raw)
      return @logger.warn("#{host}: malformed record skipped: #{Sanitizer.call(raw)[0, 200]}") unless record

      panel.apply(record)
    end

    def parse(raw)
      record = JSON.parse(raw.to_s.dup.force_encoding(Encoding::UTF_8).scrub("?"))
      OsbuildProgress::Record.valid?(record) ? record : nil
    rescue JSON::ParserError
      nil
    end

    def source_error(message)
      text = Sanitizer.call(message.text)
      text = "#{text} (exit #{message.status})" if message.status
      @logger.error("#{message.host}: #{text}")
      @panels[message.host]&.fail(text)
    end
  end
end
