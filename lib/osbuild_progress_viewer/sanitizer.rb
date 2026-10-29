# frozen_string_literal: true

require "facets/string/remove"
require "facets/regexp/op_or"

module OsbuildProgressViewer
  # Removes terminal escape sequences and control bytes from remote text.
  module Sanitizer
    OSC = /\e\][^\a\e]*(?:\a|\e\\)?/
    CSI = %r{\e\[[0-9;?]*[ -/]*[@-~]}
    OTHER_ESCAPE = /\e[@-_]?/
    CONTROL = /[\x00-\x08\x0b-\x1f\x7f]/

    PATTERN = (OSC | CSI | OTHER_ESCAPE | CONTROL).freeze

    module_function

    # @parameter text [String] the raw remote log message
    # @returns [String] sanitized text with escape sequences and control characters removed
    def call(text)
      text.to_s.dup.force_encoding(Encoding::UTF_8).scrub("?").remove(PATTERN)
    end
  end
end
