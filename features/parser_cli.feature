@parser-cli
Feature: osbuild-progress-parse CLI and the manual build script
  As an operator running build-<name>.sh by hand
  I want the same progress file the module writes
  So that the viewer works for manual builds too

  Background:
    Given a temporary osbuild_log_dir

  @fact-parser-cli
  Scenario: The CLI passes input through unchanged and writes the progress file
    When I pipe the prefix-stripped fixture "success.log" into `osbuild-progress-parse --file <log_dir>/manual-1700000000.progress.jsonl --link <log_dir>/current.progress.jsonl`
    Then the command exits with status 0
    And its stdout is byte-identical to the prefix-stripped fixture "success.log"
    And "<log_dir>/manual-1700000000.progress.jsonl" has 1699 lines
    And "<log_dir>/current.progress.jsonl" is a symlink to "<log_dir>/manual-1700000000.progress.jsonl"

  @fact-parser-cli
  Scenario: The CLI writes the same records the parser emits for the module
    When I pipe the prefix-stripped fixture "success.log" into `osbuild-progress-parse --file <log_dir>/a.progress.jsonl`
    And the parser reads the fixture "success.log" and the exit code 0
    Then the records in "<log_dir>/a.progress.jsonl" equal the parser records with "ts", "elapsed_s" and "image_path" ignored, except the result record

  @fact-parser-cli
  Scenario Outline: The CLI cannot see image-builder's exit code, so it derives the result from the output
    When I pipe the prefix-stripped fixture "<fixture>" into `osbuild-progress-parse --file <log_dir>/f.progress.jsonl`
    Then the last record of "<log_dir>/f.progress.jsonl" has event "result", status "<status>" and exit_code <exit>

    Examples:
      | fixture     | status   | exit |
      | success.log | FINISHED | 0    |
      | failure.log | FAILED   | 1    |

  @fact-parser-cli
  Scenario: --file is required
    When I run `osbuild-progress-parse` with empty stdin
    Then the command exits with a non-zero status
    And stderr contains "--file"

  @fact-parser-cli @stride @stride-tampering
  Scenario: The CLI refuses to write through a symlink at --file
    Given "<log_dir>/x.progress.jsonl" is a symlink to a file "victim.txt" containing "untouched"
    When I pipe the prefix-stripped fixture "success.log" into `osbuild-progress-parse --file <log_dir>/x.progress.jsonl`
    Then the command exits with a non-zero status
    And "victim.txt" contains exactly "untouched"

  @fact-script-template
  Scenario: The rendered script pipes image-builder into the parser with pipefail
    When I render "roles/osbuild/templates/image-builder-build.sh.j2" with osbuild_blueprint_name "fixture-ok"
    Then `bash -n` on the rendered script exits with status 0
    And the rendered script contains "set -euo pipefail"
    And the rendered script pipes "image-builder build" with "--progress verbose" into "osbuild-progress-parse --file"
    And the "--file" argument ends with ".progress.jsonl" under osbuild_log_dir
    And the "--link" argument is "<osbuild_log_dir>/current.progress.jsonl"

  @fact-script-template
  Scenario Outline: The rendered script exits with image-builder's exit code
    Given the stub image-builder is first on PATH
    And `sudo` on PATH is a stub that runs its arguments unprivileged
    And the rendered script for blueprint "fixture-ok" in a temporary output dir
    When I run the rendered script against the stub replaying "<fixture>" with SKIP_REPO_PREFLIGHT=1
    Then the script exits with status <exit>
    And a progress file for the run exists in osbuild_log_dir ending with a "result" record with status "<status>"

    Examples:
      | fixture | exit | status   |
      | success | 0    | FINISHED |
      | failure | 1    | FAILED   |

  @fact-script-template
  Scenario Outline: A progress file the parser cannot write does not change the script's exit code
    Given the stub image-builder is first on PATH
    And `sudo` on PATH is a stub that runs its arguments unprivileged
    And the rendered script for blueprint "fixture-ok" in a temporary output dir
    And the log directory is read-only
    When I run the rendered script against the stub replaying "<fixture>" with SKIP_REPO_PREFLIGHT=1
    Then the script exits with status <exit>
    And the script stdout contains the last line image-builder printed for "<fixture>"
    And stderr contains "passing input through without a progress file"
    And stderr contains "warning: result record not written"

    Examples:
      | fixture | exit |
      | success | 0    |
      | failure | 1    |
