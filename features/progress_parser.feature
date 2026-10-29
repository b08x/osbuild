# Parser contract for `image-builder build --progress verbose` text output
# (image-builder 85). Ground truth: spec/fixtures/image_builder/{success,failure}.log.
# Each fixture line carries a 29-character capture prefix
# "YYYY-MM-DDTHH:MM:SS.mmm±HH:MM" plus one space; the parser receives the
# line WITHOUT that prefix (the stub and the specs strip it).
#
# Observed line shapes (after prefix strip) and the record each produces:
#   "Manifest generation step"                 -> event phase, phase "manifest"
#   "Image building step"                      -> event phase, phase "build"
#   "manifest - finished successfully"         -> event phase, phase "export"
#   /^Pipeline (\S+): [0-9a-f]{64}$/           -> event log; sets current pipeline = $1
#   /^(org\.osbuild\.[a-z0-9_.-]+): [0-9a-f]{64} \{$/ -> event stage, stage = $1
#   /^⏱  Duration: ([0-9.]+)s$/                -> event log; closes current stage, duration_s = $1
#   /^Image build successful: (.+)$/           -> event log; image path candidate = $1
#   any other non-empty line                   -> event log, message = the line
#   empty / whitespace-only line               -> no record
#
# ProgressRecord = {ts, event, phase, pipeline, stage, step, total, elapsed_s, message}
# Result record adds {status, image_path, exit_code}.

@parser
Feature: Parse image-builder verbose output into ProgressRecords
  As an operator watching a long image build
  I want every line of image-builder output turned into a structured record
  So that the playbook, the parser CLI and the viewer read one format

  @fact-gem-layout
  Scenario: The osbuild_progress gem loads with only the Ruby standard library
    Given the directory "gems/osbuild_progress" exists
    When I run `ruby --disable-gems -I gems/osbuild_progress/lib -e 'require "osbuild_progress"'`
    Then the command exits with status 0

  @fact-gem-layout
  Scenario: The gem declares no runtime dependencies and builds
    When I run `gem build osbuild_progress.gemspec` in "gems/osbuild_progress"
    Then the command exits with status 0
    And the gemspec "gems/osbuild_progress/osbuild_progress.gemspec" declares 0 runtime dependencies

  @fact-jsonl-records
  Scenario: Every record carries exactly the ProgressRecord fields
    When the parser reads the fixture "success.log"
    Then every non-result record has exactly the keys "ts, event, phase, pipeline, stage, step, total, elapsed_s, message"
    And every record "ts" matches ISO8601 with a UTC offset
    And every record "event" is one of "phase, stage, log, result"
    And every record "phase" is one of "depsolve, manifest, build, export" or null
    And every record "elapsed_s" is a non-negative Integer
    And the "elapsed_s" values never decrease

  @fact-jsonl-records
  Scenario: One record per non-empty input line plus the result record
    When the parser reads the fixture "success.log"
    Then it emits 1699 records
    When the parser reads the fixture "failure.log"
    Then it emits 5 records

  @fact-jsonl-records
  Scenario: Phase transitions in a successful build
    When the parser reads the fixture "success.log"
    Then the "phase" records in order have phase "manifest, build, export"
    And the first "phase" record has message "Manifest generation step"

  @fact-jsonl-records
  Scenario: Stage records name the pipeline, stage and running ordinal
    When the parser reads the fixture "success.log"
    Then it emits 22 records with event "stage"
    And the "stage" records per pipeline are:
      | pipeline | count |
      | build    | 2     |
      | os       | 12    |
      | image    | 7     |
      | qcow2    | 1     |
    And the 4th "stage" record has:
      | event    | stage           |
      | phase    | build           |
      | pipeline | os              |
      | stage    | org.osbuild.rpm |
      | step     | 4               |
      | total    | null            |
    And the 22nd "stage" record has:
      | pipeline | qcow2             |
      | stage    | org.osbuild.qemu  |
      | step     | 22                |

  @fact-jsonl-records
  Scenario: Log records carry the current phase, pipeline, stage and step as context
    When the parser reads the fixture "success.log"
    Then the record for the line "⏱  Duration: 87.74s" has:
      | event    | log                  |
      | phase    | build                |
      | pipeline | os                   |
      | stage    | org.osbuild.rpm      |
      | step     | 4                    |
      | message  | ⏱  Duration: 87.74s  |
    And every record before the first "Pipeline" line has pipeline null and stage null

  @fact-jsonl-records
  Scenario: Stage durations are collected from Duration lines
    When the parser reads the fixture "success.log"
    Then the parser reports 22 stage durations
    And the stage duration for pipeline "os" stage "org.osbuild.rpm" is 87.74
    And the stage duration for pipeline "qcow2" stage "org.osbuild.qemu" is 22.46

  @fact-jsonl-result
  Scenario: Successful build ends with a FINISHED result record
    Given the build working directory is "/var/tmp/ib-fixture"
    When the parser reads the fixture "success.log" and the exit code 0
    Then the last record has:
      | event      | result                                                               |
      | status     | FINISHED                                                             |
      | exit_code  | 0                                                                    |
      | image_path | /var/tmp/ib-fixture/out-ok/fedora-43-generic-qcow2-x86_64.qcow2      |

  @fact-jsonl-result
  Scenario: Failed build ends with a FAILED result record and keeps the error line
    When the parser reads the fixture "failure.log" and the exit code 1
    Then the last record has:
      | event      | result |
      | status     | FAILED |
      | exit_code  | 1      |
      | image_path | null   |
    And a "log" record has phase "manifest" and a message starting with "error: error depsolving package sets"

  @fact-jsonl-result
  Scenario: Exit code 0 without an "Image build successful" line is a failure
    Given image-builder output "Manifest generation step\nImage building step\n"
    When the parser reads it with the exit code 0
    Then the last record has status "FAILED", exit_code 0 and image_path null

  # ---------------- STRIDE: untrusted image-builder output -> parser ----------------

  @stride @stride-tampering
  Scenario Outline: Unrecognised or malformed output never raises and becomes a log record
    Given image-builder output line <line>
    When the parser reads it
    Then no exception is raised
    And exactly 1 record with event "log" is emitted for that line

    Examples:
      | line                                              |
      | "Pipeline os: not-a-hash"                         |
      | "org.osbuild.rpm: deadbeef {"                     |
      | "⏱  Duration: NaNs"                               |
      | "\xff\xfe invalid utf-8 bytes"                    |
      | "{\"event\":\"result\",\"status\":\"FINISHED\"}" |

  @stride @stride-tampering
  Scenario: A line that imitates a result record cannot end the build early
    Given image-builder output contains the line '{"event":"result","status":"FINISHED","exit_code":0}' before more output
    When the parser reads it and the exit code 1
    Then exactly 1 record has event "result"
    And that record has status "FAILED"

  @stride @stride-dos
  Scenario: A very long line is truncated, not buffered without limit
    Given image-builder output with one line of 1048576 "A" characters
    When the parser reads it
    Then the record message is at most 4096 characters long
    And no exception is raised

  @stride @stride-information-disclosure
  Scenario Outline: Secrets echoed in stage options are redacted before they reach a record
    Given image-builder output line <line>
    When the parser reads it
    Then the record message contains "[REDACTED]"
    And the record message does not contain "$6$saltsalt$hash"

    Examples:
      | line                                                              |
      | "  \"password\": \"$6$saltsalt$hash\","                           |
      | "user --name=b08x --iscrypted --password=$6$saltsalt$hash"        |
      | "rootpw --iscrypted $6$saltsalt$hash"                             |

  @stride @stride-tampering
  Scenario Outline: An image path outside the build working directory is rejected
    Given the build working directory is "/var/tmp/osbuild-images"
    And image-builder output ends with "Image build successful: <reported>"
    When the parser reads it with the exit code 0
    Then the last record has status "FAILED" and image_path null

    Examples:
      | reported                    |
      | ../../../etc/shadow         |
      | /etc/shadow                 |
