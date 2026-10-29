# The JSON Lines progress file is the only structured log of the module.
# Path: {{ osbuild_log_dir }}/{{ osbuild_blueprint_name }}-<epoch>.progress.jsonl
# Link: {{ osbuild_log_dir }}/current.progress.jsonl -> newest progress file
# osbuild_log_dir defaults to /var/tmp/osbuild-logs (world-writable, sticky parent).
#
# Automated runs: `ansible-playbook -i localhost, -e ansible_connection=local
# -e ansible_become=false` with a stub `image-builder` first on PATH. The stub
# replays spec/fixtures/image_builder/<name>.log with the 30-character capture
# prefix stripped, writes lines starting with "error:" to stderr and all other
# lines to stdout, creates an empty file at the path named on an
# "Image build successful: <path>" line (relative to its cwd), appends its own
# argv (one JSON array per invocation) to $STUB_ARGV_LOG, and exits with the
# code in <name>.exit.

@progress-file
Feature: Progress file and current symlink
  As an operator
  I want each build to write its own append-only progress file and a stable link to the newest one
  So that a viewer can follow the current build and earlier builds stay inspectable

  Background:
    Given a temporary osbuild_log_dir
    And a temporary osbuild_output_dir
    And the stub image-builder is first on PATH

  @fact-jsonl-path
  Scenario: The progress file is named after the blueprint and the start epoch
    Given osbuild_blueprint_name is "fixture-ok"
    When I run the build playbook against the stub replaying "success"
    Then osbuild_log_dir contains exactly 1 file matching "fixture-ok-<epoch>.progress.jsonl" where <epoch> is 10 digits
    And "current.progress.jsonl" in osbuild_log_dir is a symlink to that file

  @fact-jsonl-path
  Scenario: A second build moves the link and keeps the earlier file
    Given osbuild_blueprint_name is "fixture-ok"
    When I run the build playbook against the stub replaying "success"
    And I wait until the epoch changes
    And I run the build playbook against the stub replaying "failure"
    Then osbuild_log_dir contains 2 files matching "fixture-ok-*.progress.jsonl"
    And "current.progress.jsonl" points to the file with the larger epoch
    And the earlier file still ends with a "result" record with status "FINISHED"

  @fact-jsonl-records
  Scenario: Records are flushed line by line while the build runs
    Given the stub pauses for 5 seconds after replaying line 3 of "success"
    When I start the build playbook against the stub replaying "success" in the background
    And I wait 2 seconds
    Then "current.progress.jsonl" contains at least 3 complete JSON lines
    And every line in it parses as a JSON object

  @fact-jsonl-result
  Scenario Outline: The last line of the progress file is the result record
    When I run the build playbook against the stub replaying "<fixture>"
    Then the last line of "current.progress.jsonl" is a JSON object with:
      | event     | result     |
      | status    | <status>   |
      | exit_code | <exit>     |
    And it has the key "image_path"

    Examples:
      | fixture | status   | exit |
      | success | FINISHED | 0    |
      | failure | FAILED   | 1    |

  # ---------------- STRIDE: root writes into a shared directory ----------------

  @stride @stride-information-disclosure
  Scenario: The progress file is created with mode 0644 regardless of umask
    Given the process umask is 0000
    When I run the build playbook against the stub replaying "success"
    Then the progress file has mode 0644
    And the progress file is not group-writable or world-writable

  @stride @stride-tampering @stride-elevation-of-privilege
  Scenario: A pre-planted current.progress.jsonl symlink does not redirect writes
    Given a file "victim.txt" outside osbuild_log_dir containing "untouched"
    And "current.progress.jsonl" in osbuild_log_dir is a symlink to "victim.txt"
    When I run the build playbook against the stub replaying "success"
    Then "victim.txt" contains exactly "untouched"
    And "current.progress.jsonl" is a symlink to the new progress file in osbuild_log_dir
    And no file named like "current.progress.jsonl.tmp*" remains in osbuild_log_dir

  @stride @stride-tampering @stride-elevation-of-privilege
  Scenario: A pre-planted symlink at the progress file path itself is refused
    Given the module param progress_file is "<log_dir>/fixture-ok-1111111111.progress.jsonl"
    And that path is a symlink to a file "victim.txt" containing "untouched"
    When I run the osbuild_image_build module against the stub replaying "success"
    Then the module fails with a message containing "progress_file"
    And "victim.txt" contains exactly "untouched"
    And the stub argv log is empty

  @stride @stride-tampering
  Scenario: The link swap is atomic
    Given "current.progress.jsonl" in osbuild_log_dir is a symlink to an earlier progress file
    And a watcher calls readlink on "current.progress.jsonl" every 10 milliseconds
    When I run the build playbook against the stub replaying "success"
    Then the watcher never observed "current.progress.jsonl" missing
