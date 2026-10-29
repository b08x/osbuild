# frozen_string_literal: true

module OsbuildProgress
  # Removes credentials that image-builder echoes in stage options.
  module Redactor
    MARK = "[REDACTED]"
    RULES = [
      [/("(?:password|passwd|secret|token|key)"\s*:\s*")[^"]*(")/i, "\\1#{MARK}\\2"],
      [/(--(?:password|passwd)(?:=|\s+))\S+/i, "\\1#{MARK}"],
      [/(\brootpw\b(?:\s+--\S+)*\s+)(?!--)\S+/, "\\1#{MARK}"],
      [/\$(?:1|2[aby]?|5|6|y|gy|7)\$[^\s"',]+/, MARK]
    ].freeze

    module_function

    def call(text)
      RULES.reduce(text) { |out, (pattern, replacement)| out.gsub(pattern, replacement) }
    end
  end
end
