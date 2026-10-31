# End-to-end through ansible-playbook on localhost:
#   ansible-playbook -i localhost, -e ansible_connection=local -e ansible_become=false \
#     <test playbook that runs role osbuild tasks_from build.yml>
# with the stub image-builder first on PATH (see progress_file.feature header).
# build_poll.yml runs one inline poller (osbuild-progress-parse --watch); its
# stdout lines are built from the last line of current.progress.jsonl:
#   stage + total  : "[build] [██████░░░░░░░░░░░░░░] 30% · pipeline <pipeline> · stage <step>/<total> <stage> · <elapsed>"
#   stage, no total: "[build] [<spinner>] · pipeline <pipeline> · stage <step> <stage> · <elapsed>"
#   no stage yet   : "[build] [<spinner>] · phase <phase> · <elapsed>"
#   result record  : "[build] <status> exit <exit_code> · <elapsed>"
#   no progress yet: "[build] [<spinner>] waiting for progress file"
#   timed out       : "[build] timed out"
# <elapsed> from elapsed_s: under 1 hour "<m>m<ss>s", otherwise "<h>h<mm>m<ss>s".

@playbook
Feature: Asynchronous build with an inline progress poller
  As an operator running the osbuild role
  I want one command to redraw the build progress in place until the job finishes
  So that a four-hour build does not look hung

  Background:
    Given a temporary osbuild_log_dir
    And a temporary osbuild_output_dir
    And the stub image-builder is first on PATH
    And osbuild_progress_interval is 1
    And osbuild_blueprint_name is "fixture-ok"

  @fact-poll-loop
  Scenario: build.yml launches the module async without blocking
    Then the task in "roles/osbuild/tasks/build.yml" that calls "osbuild_image_build" has "async: {{ osbuild_build_timeout }}" and "poll: 0"
    And "roles/osbuild/tasks/build_poll.yml" runs the inline poller with "--watch", "--interval" and "--timeout"
    And "roles/osbuild/tasks/build_poll.yml" no longer pauses, debugs or includes itself again
    And "roles/osbuild/defaults/main.yml" sets "osbuild_progress_interval" to 30

  @fact-poll-loop @fact-poll-line
  Scenario: The inline poller prints progress lines until the job finishes
    Given the stub sleeps 300 milliseconds between replayed lines for the first 12 lines of "success"
    When I run the build playbook against the stub replaying "success"
    Then the playbook exits with status 0
    And the poller printed at least 2 progress lines
    And every progress line matches one of the poll-line formats
    And the last progress line is "[build] FINISHED exit 0 · <elapsed>"

  @fact-poll-line
  Scenario: A poll during a stage shows pipeline, stage ordinal and stage name
    Given the stub pauses for 4 seconds after replaying the line "org.osbuild.rpm: <hash> {" that starts pipeline "os"
    When I run the build playbook against the stub replaying "success"
    Then the poller printed a line matching "^\[build\] \[[⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏]\] · pipeline os · stage 4 org\.osbuild\.rpm · \d+m\d{2}s$"

  @fact-poll-line
  Scenario Outline: The poll line is built from the last progress record
    Given the last line of current.progress.jsonl is <record>
    When build_poll.yml renders the poll line
    Then the poll line is "<line>"

    Examples:
      | record                                                                                                                                                                  | line                                                                                                                              |
      | {"ts":"2026-10-29T03:00:00-04:00","event":"log","phase":"build","pipeline":"os","stage":"org.osbuild.rpm","step":12,"total":40,"elapsed_s":312,"message":"x"}             | [build] [██████░░░░░░░░░░░░░░] 30% · pipeline os · stage 12/40 org.osbuild.rpm · 5m12s                                              |
      | {"ts":"2026-10-29T03:00:00-04:00","event":"stage","phase":"build","pipeline":"image","stage":"org.osbuild.sfdisk","step":16,"total":null,"elapsed_s":42,"message":null} | [build] [⠋] · pipeline image · stage 16 org.osbuild.sfdisk · 0m42s                                                                  |
      | {"ts":"2026-10-29T03:00:00-04:00","event":"phase","phase":"manifest","pipeline":null,"stage":null,"step":null,"total":null,"elapsed_s":8,"message":"Manifest generation step"} | [build] [⠋] · phase manifest · 0m08s                                                                                             |
      | {"ts":"2026-10-29T03:00:00-04:00","event":"result","phase":"build","pipeline":"qcow2","stage":"org.osbuild.qemu","step":22,"total":null,"elapsed_s":3725,"message":null,"status":"FINISHED","image_path":"/x.qcow2","exit_code":0} | [build] FINISHED exit 0 · 1h02m05s |

  @fact-poll-line
  Scenario: A poll before the progress file exists does not fail the play
    Given the stub sleeps 3 seconds before its first line
    And the module creates the progress file only when the first record is written
    When I run the build playbook against the stub replaying "success"
    Then the playbook exits with status 0
    And no poll task reported a failure

  @fact-poll-loop
  Scenario: A build that exceeds osbuild_build_timeout fails the play and leaves no image-builder behind
    Given osbuild_build_timeout is 3
    And the stub sleeps 60 seconds after its first line
    When I run the build playbook against the stub replaying "success"
    Then the playbook exits with a non-zero status within 30 seconds
    And the playbook output contains "timed out"
    And osbuild_log_dir contains a file matching "build-failure-*.log" containing "Status: FAILED"
    And no stub image-builder process is still running

  @fact-image-path
  Scenario: The success path copies the module's image_path, not the newest file
    Given osbuild_output_dir contains "decoy.qcow2" with an mtime 1 hour in the future
    And the stub writes "fixture-ok-image" into the image file it reports
    When I run the build playbook against the stub replaying "success"
    Then the playbook exits with status 0
    And "<output_dir>/<osbuild_output_filename>" contains exactly "fixture-ok-image"
    And "roles/osbuild/tasks/build.yml" contains no "ansible.builtin.find" task

  @fact-module-failure
  Scenario: The rescue block writes the module's failure fields into the failure report
    Given osbuild_blueprint_name is "fixture-fail"
    And osbuild_keep_logs is true
    When I run the build playbook against the stub replaying "failure"
    Then the playbook exits with a non-zero status
    And the playbook output contains "Image build failed."
    And osbuild_log_dir contains exactly 1 file matching "build-failure-*.log"
    And that report contains the lines:
      | Status: FAILED          |
      | Exit code: 1            |
    And that report contains "Progress file: <log_dir>/fixture-fail-"
    And that report contains "Command: image-builder build qcow2"
    And that report contains "missing packages: this-package-does-not-exist-osbuild-fixture"

  @fact-check-mode
  Scenario: --check runs no build and does not report a timeout
    Given osbuild_verbose is true
    When I run the build playbook in check mode against the stub replaying "success"
    Then the playbook exits with status 0
    And no task in the playbook failed, rescued or not
    And the playbook output contains "image-builder build qcow2 --distro fedora-43"
    And the stub image-builder was not run
    And osbuild_log_dir contains no "*.progress.jsonl" file

  @fact-bootc-untouched
  Scenario: tasks/bootc.yml is unchanged from the baseline
    When I run `git diff --exit-code 330dfd5 -- roles/osbuild/tasks/bootc.yml`
    Then the command exits with status 0
