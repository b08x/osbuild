# Module: roles/osbuild/library/osbuild_image_build
# Invoked directly with `ansible -i localhost, -c local -M roles/osbuild/library
# -m osbuild_image_build -a '<json args>' localhost` or through a test playbook,
# with the stub image-builder first on PATH (see progress_file.feature header).
# The module runs image-builder with cwd = output_dir.
#
# The first record the module writes is a header log record:
#   {event: "log", phase: null, ..., message: "build blueprint=<name> distro=<distro> image_type=<type>"}
# where <name> is the basename of the blueprint param without ".toml".
# It gives the viewer its panel title within the pinned ProgressRecord fields.

@module
Feature: osbuild_image_build Ansible module
  As a playbook author
  I want one module that runs image-builder, records progress and returns a structured result
  So that build.yml no longer shells out or guesses which image was produced

  Background:
    Given a temporary osbuild_log_dir
    And a temporary osbuild_output_dir
    And the stub image-builder is first on PATH
    And the base module args are:
      | image_type    | qcow2                                          |
      | distro        | fedora-43                                      |
      | blueprint     | fixture-ok.toml                                |
      | output_dir    | <output_dir>                                   |
      | progress_file | <log_dir>/fixture-ok-1700000000.progress.jsonl |
      | progress_link | <log_dir>/current.progress.jsonl               |

  @fact-module-exists
  Scenario: The module is a Ruby AnsibleModule script for system Ruby
    Then the file "roles/osbuild/library/osbuild_image_build" starts with the line "#!/usr/bin/ruby"
    And it contains the line "# WANT_JSON"
    And it contains `require "osbuild_progress"`
    And it defines a class that subclasses AnsibleModule
    And `ruby -c roles/osbuild/library/osbuild_image_build` exits with status 0

  @fact-module-exists
  Scenario: build.yml runs the module with become
    Then the task in "roles/osbuild/tasks/build.yml" that calls "osbuild_image_build" has "become: true"

  @fact-module-params
  Scenario Outline: A missing required parameter fails before image-builder starts
    Given the module args omit "<param>"
    When I run the osbuild_image_build module against the stub replaying "success"
    Then the module fails with a message containing "<param>"
    And the stub argv log is empty

    Examples:
      | param         |
      | image_type    |
      | distro        |
      | blueprint     |
      | output_dir    |
      | progress_file |

  @fact-module-params
  Scenario: Optional parameters take their defaults
    When I run the osbuild_image_build module against the stub replaying "success"
    Then the stub argv log has 1 invocation
    And that argv contains "--with-buildlog"
    And that argv does not contain "--extra-repo"
    And that argv does not contain "--image-size"

  @fact-module-params
  Scenario: with_buildlog false drops the flag
    Given the module arg "with_buildlog" is false
    When I run the osbuild_image_build module against the stub replaying "success"
    Then that argv does not contain "--with-buildlog"

  @fact-module-exec
  Scenario: The module runs image-builder as an argv array
    Given the module arg "extra_repos" is ["https://a.example/repo", "https://b.example/repo"]
    And the module arg "image_size" is "20G"
    When I run the osbuild_image_build module against the stub replaying "success"
    Then the stub argv log has exactly this invocation:
      | build                     |
      | qcow2                     |
      | --distro                  |
      | fedora-43                 |
      | --blueprint               |
      | fixture-ok.toml           |
      | --extra-repo              |
      | https://a.example/repo    |
      | --extra-repo              |
      | https://b.example/repo    |
      | --image-size              |
      | 20G                       |
      | --progress                |
      | verbose                   |
      | --with-buildlog           |
    And the stub ran with its working directory set to output_dir
    And the module result "cmd" is that argv prefixed with "image-builder"

  @fact-jsonl-records
  Scenario: The module writes the header record first
    When I run the osbuild_image_build module against the stub replaying "success"
    Then the first line of the progress file is a "log" record with message "build blueprint=fixture-ok distro=fedora-43 image_type=qcow2"
    And the progress file has 1700 lines

  @fact-module-success
  Scenario: A successful build returns the full result contract
    When I run the osbuild_image_build module against the stub replaying "success"
    Then the module result has:
      | changed       | true                                                              |
      | status        | FINISHED                                                          |
      | exit_code     | 0                                                                 |
      | image_path    | <output_dir>/out-ok/fedora-43-generic-qcow2-x86_64.qcow2          |
      | progress_file | <log_dir>/fixture-ok-1700000000.progress.jsonl                    |
    And the module result "duration_s" is a non-negative number
    And the module result "stages" has 22 entries, each with keys "pipeline, stage, duration_s"
    And the module result "stages" contains {"pipeline": "os", "stage": "org.osbuild.rpm", "duration_s": 87.74}
    And the module result "stdout_tail" has at most 50 lines and ends with "Image build successful: out-ok/fedora-43-generic-qcow2-x86_64.qcow2"
    And the module result "stderr_tail" has at most 50 lines
    And the module result "cmd" is a list of strings

  @fact-module-failure
  Scenario: A failed build calls fail_json with the same fields
    Given the module arg "blueprint" is "fixture-fail.toml"
    When I run the osbuild_image_build module against the stub replaying "failure"
    Then the module fails
    And the module result has:
      | status     | FAILED |
      | exit_code  | 1      |
      | image_path | null   |
    And the module result has the keys "progress_file, duration_s, stages, stdout_tail, stderr_tail, cmd"
    And the module result "stderr_tail" contains "missing packages: this-package-does-not-exist-osbuild-fixture"

  @fact-module-failure
  Scenario: An exception inside the gem becomes fail_json, not a traceback
    Given the progress_file directory does not exist and cannot be created
    When I run the osbuild_image_build module against the stub replaying "success"
    Then the module fails with a message containing "progress_file"
    And the module stdout is a single JSON object
    And the module stdout does not contain "Traceback" or ".rb:"

  @fact-check-mode
  Scenario: Check mode returns the argv and does not run image-builder
    When I run the osbuild_image_build module in check mode against the stub replaying "success"
    Then the module result "changed" is false
    And the module result "cmd" is ["image-builder", "build", "qcow2", "--distro", "fedora-43", "--blueprint", "fixture-ok.toml", "--progress", "verbose", "--with-buildlog"]
    And the stub argv log is empty
    And no progress file exists in osbuild_log_dir

  @fact-jsonl-records
  Scenario: The module writes nothing to stdout except its result JSON
    When I run the osbuild_image_build module against the stub replaying "success"
    Then the module stdout is a single JSON object
    And the module stdout does not contain "Manifest generation step" outside the "stdout_tail" value

  # ---------------- STRIDE: module params -> image-builder process ----------------

  @stride @stride-tampering @stride-elevation-of-privilege
  Scenario Outline: Shell metacharacters in params reach image-builder as literal arguments
    Given a canary path "<scratch>/pwned" that does not exist
    And the module arg "<param>" is <value>
    When I run the osbuild_image_build module against the stub replaying "success"
    Then the stub argv log has 1 invocation
    And that argv contains the element <element>
    And the canary path "<scratch>/pwned" does not exist

    Examples:
      | param       | value                                                  | element                                              |
      | extra_repos | ["https://a.example/repo; touch <scratch>/pwned"]      | "https://a.example/repo; touch <scratch>/pwned"      |
      | extra_repos | ["https://a.example/$(touch <scratch>/pwned)"]         | "https://a.example/$(touch <scratch>/pwned)"         |
      | blueprint   | "bp`touch <scratch>/pwned`.toml"                       | "bp`touch <scratch>/pwned`.toml"                     |
      | image_size  | "20G && touch <scratch>/pwned"                         | "20G && touch <scratch>/pwned"                       |

  @stride @stride-tampering
  Scenario Outline: A value that starts with "-" is rejected before image-builder starts
    Given the module arg "<param>" is <value>
    When I run the osbuild_image_build module against the stub replaying "success"
    Then the module fails with a message containing "<param>"
    And the stub argv log is empty

    Examples:
      | param       | value                         |
      | extra_repos | ["--output-dir=/etc"]         |
      | blueprint   | "--help"                      |
      | image_type  | "-v"                          |
      | distro      | "--distro=rhel-9"             |

  @stride @stride-repudiation
  Scenario: The failure result records what ran and where its log is
    Given the module arg "blueprint" is "fixture-fail.toml"
    When I run the osbuild_image_build module against the stub replaying "failure"
    Then the module result "cmd" equals the argv in the stub argv log prefixed with "image-builder"
    And the module result "progress_file" names a file whose last record has status "FAILED" and exit_code 1
