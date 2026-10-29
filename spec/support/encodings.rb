# frozen_string_literal: true

# Makes Ruby transcode every text-mode IO opened inside the block: default
# external ISO-8859-1, default internal UTF-8. A stream that is not in binary
# mode then alters or rejects non-ASCII bytes, so examples can show that the
# progress code reads and writes raw bytes.
module EncodingHelpers
  def with_transcoding_defaults
    verbose = $VERBOSE
    external = Encoding.default_external
    internal = Encoding.default_internal
    $VERBOSE = nil
    Encoding.default_external = Encoding::ISO_8859_1
    Encoding.default_internal = Encoding::UTF_8
    yield
  ensure
    Encoding.default_external = external
    Encoding.default_internal = internal
    $VERBOSE = verbose
  end
end
