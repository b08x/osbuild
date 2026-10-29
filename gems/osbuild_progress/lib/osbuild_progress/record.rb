# frozen_string_literal: true

module OsbuildProgress
  # The ProgressRecord schema shared by the parser, module, CLI, poll task and viewer.
  #
  #   {ts, event, phase, pipeline, stage, step, total, elapsed_s, message}
  #   result records add {status, image_path, exit_code}
  module Record
    EVENTS = %w[phase stage log result].freeze
    PHASES = %w[depsolve manifest build export].freeze
    STATUSES = %w[FINISHED FAILED].freeze
    FIELDS = %w[ts event phase pipeline stage step total elapsed_s message].freeze
    RESULT_FIELDS = %w[status image_path exit_code].freeze
    CONTEXT = %i[phase pipeline stage step total].freeze
    MAX_MESSAGE = 4096
    INTEGER_FIELDS = %w[step total elapsed_s exit_code].freeze
    STRING_FIELDS = %w[pipeline stage message image_path].freeze

    module_function

    # @returns [Hash] a record with every base field, in schema order.
    def build(event:, elapsed_s:, context: {}, message: nil, time: Time.now)
      values = [time.iso8601, event, *CONTEXT.map { |key| context[key] }, elapsed_s, message]
      FIELDS.zip(values).to_h
    end

    # The first record the module writes; it names the build for viewers.
    def header(blueprint:, distro:, image_type:, elapsed_s: 0)
      name = File.basename(blueprint.to_s, ".toml")
      build(event: "log", elapsed_s: elapsed_s,
            message: "build blueprint=#{name} distro=#{distro} image_type=#{image_type}")
    end

    # Parses the header message back into its parts, or nil.
    def parse_header(message)
      match = /\Abuild blueprint=(\S*) distro=(\S*) image_type=(\S*)\z/.match(message.to_s)
      match && { blueprint: match[1], distro: match[2], image_type: match[3] }
    end

    # True when +record+ is a Hash with the schema's value types.
    def valid?(record)
      record.is_a?(Hash) &&
        EVENTS.include?(record["event"]) &&
        optional?(record["phase"]) { |v| PHASES.include?(v) } &&
        typed?(record, INTEGER_FIELDS, Integer) &&
        typed?(record, STRING_FIELDS, String)
    end

    def optional?(value)
      value.nil? || yield(value)
    end

    # True when every one of +keys+ is absent, nil, or a +type+.
    def typed?(record, keys, type)
      keys.all? { |key| optional?(record[key]) { |v| v.is_a?(type) } }
    end
    private_class_method :typed?

    # "<m>m<ss>s" under one hour, "<h>h<mm>m<ss>s" otherwise.
    def format_elapsed(seconds)
      seconds = 0 unless seconds.is_a?(Integer) && seconds.positive?
      hours, rest = seconds.divmod(3600)
      minutes, secs = rest.divmod(60)
      return format("%<m>dm%<s>02ds", m: minutes, s: secs) if hours.zero?

      format("%<h>dh%<m>02dm%<s>02ds", h: hours, m: minutes, s: secs)
    end
  end
end
