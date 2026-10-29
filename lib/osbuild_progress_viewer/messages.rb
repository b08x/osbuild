# frozen_string_literal: true

require "bubbletea"

module OsbuildProgressViewer
  # A raw line from a host's progress source.
  class LineMessage < Bubbletea::Message
    attr_reader :host, :line

    def initialize(host:, line:)
      super()
      @host = host
      @line = line
    end
  end

  # A source failure (ssh exit, unreadable file).
  class SourceErrorMessage < Bubbletea::Message
    attr_reader :host, :text, :status

    def initialize(host:, text:, status: nil)
      super()
      @host = host
      @text = text
      @status = status
    end
  end

  # The source's file does not exist yet.
  class WaitingMessage < Bubbletea::Message
    attr_reader :host, :path

    def initialize(host:, path:)
      super()
      @host = host
      @path = path
    end
  end

  # Periodic refresh: drain sources and advance spinners.
  class TickMessage < Bubbletea::Message; end
end
