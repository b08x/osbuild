# STRIDE misuse cases for trust-boundary crossings not covered in the other feature files:
#   1. progress file content -> build_poll.yml -> ansible-playbook output
#   2. Jinja variables       -> image-builder-build.sh.j2 -> bash
#   3. viewer CLI flags / inventory host vars -> ssh remote command (the remote
#      side joins ssh's trailing arguments into ONE string and runs it with the
#      remote user's shell, so an argv array on the controller is not enough)
# Formats and step phrasing follow playbook_build.feature, parser_cli.feature and viewer.feature.

@misuse
Feature: Misuse at the poll, script and ssh boundaries
  As the owner of the builder hosts
  I want data that crosses a process or host boundary treated as data
  So that a crafted record, blueprint name or path cannot run commands

  # ---------------- 1. progress file -> poll line ----------------

  @fact-poll-line @stride @stride-tampering @stride-elevation-of-privilege
  Scenario: Template syntax inside a progress record is printed literally and never evaluated
    Given a temporary osbuild_log_dir
    And a canary path "<scratch>/pwned" that does not exist
    And the last line of current.progress.jsonl is a "stage" record with pipeline "os" and stage "{{ lookup('pipe', 'touch <scratch>/pwned') }}"
    When build_poll.yml renders the poll line
    Then the poll line contains "{{ lookup('pipe', 'touch <scratch>/pwned') }}"
    And the canary path "<scratch>/pwned" does not exist

  @fact-poll-line @stride @stride-dos
  Scenario Outline: A truncated or non-JSON last line does not fail the poll task
    Given a temporary osbuild_log_dir
    And the last line of current.progress.jsonl is <line>
    When build_poll.yml renders the poll line
    Then the poll task does not fail
    And the poll line starts with "[build] "

    Examples:
      | line                         |
      | "{\"event\":\"stage\",\"pip" |
      | "not json at all"            |
      | "[1,2,3]"                    |

  # ---------------- 2. Jinja variables -> manual build script ----------------

  @fact-script-template @stride @stride-tampering @stride-elevation-of-privilege
  Scenario Outline: Values with shell metacharacters stay literal in the rendered script
    Given a canary path "<scratch>/pwned" that does not exist
    And the stub image-builder is first on PATH
    And `sudo` on PATH is a stub that runs its arguments unprivileged
    When I render "roles/osbuild/templates/image-builder-build.sh.j2" with <var> set to <value>
    And I run the rendered script against the stub replaying "success" with SKIP_REPO_PREFLIGHT=1
    Then the canary path "<scratch>/pwned" does not exist
    And the stub argv log contains the element <element>

    Examples:
      | var                    | value                                   | element                                     |
      | osbuild_blueprint_name | "bp$(touch <scratch>/pwned)"            | "bp$(touch <scratch>/pwned).toml"           |
      | osbuild_image_size     | "20G; touch <scratch>/pwned"            | "20G; touch <scratch>/pwned"                |

  @fact-script-template @stride @stride-tampering
  Scenario: The progress file path in the rendered script is quoted
    Given a canary path "<scratch>/pwned" that does not exist
    When I render "roles/osbuild/templates/image-builder-build.sh.j2" with osbuild_log_dir set to "<scratch>/logs dir;touch <scratch>/pwned"
    And I run the rendered script against the stub replaying "success" with SKIP_REPO_PREFLIGHT=1
    Then the canary path "<scratch>/pwned" does not exist
    And "<scratch>/logs dir;touch <scratch>/pwned/current.progress.jsonl" is a symlink

  # ---------------- 3. viewer -> ssh remote command ----------------

  @fact-viewer-hosts @stride @stride-tampering @stride-elevation-of-privilege
  Scenario Outline: The remote tail path is shell-quoted so the remote shell sees one literal argument
    Given an inventory file with host "tinybot" at ansible_host "192.168.41.11"
    When the viewer model is built with HOST "tinybot" and --file <path>
    Then the remote command string the ssh argv carries, split by a POSIX shell, is exactly:
      | tail   |
      | -n     |
      | +1     |
      | -F     |
      | <path> |

    Examples:
      | path                                         |
      | /var/tmp/osbuild-logs/a b.progress.jsonl     |
      | /tmp/x.progress.jsonl; touch /tmp/pwned      |
      | /tmp/$(id).progress.jsonl                    |
      | -n.progress.jsonl                            |

  @fact-viewer-hosts @stride @stride-spoofing
  Scenario: An unknown host key puts the panel in an error state without prompting
    Given the viewer model has panels "gir" and "tinybot"
    When the "tinybot" source reports "Host key verification failed." with exit status 255
    Then the "tinybot" panel view contains "Host key verification failed"
    And no prompt was written to the terminal
    And the model has not returned a quit command
    And "~/.cache/osbuild-progress/viewer.log" contains "tinybot" and "Host key verification failed"

  @fact-viewer-exit @stride @stride-dos
  Scenario: Quitting the viewer leaves no ssh child process behind
    Given `ssh` on PATH is a stub that sleeps forever
    And an inventory file with host "tinybot" at ansible_host "192.168.41.11"
    When I run `bundle exec bin/osbuild-progress tinybot` in a pseudo-terminal and press "q" after 1 second
    Then the process exits with status 0 within 3 seconds
    And no stub ssh process started by the viewer is still running

  @fact-viewer-panel @stride @stride-dos
  Scenario: An oversized remote line is discarded, not buffered without limit
    Given the viewer model has panel "tinybot"
    When panel "tinybot" receives a raw line of 1048576 "A" characters
    Then no exception is raised
    And the "tinybot" panel keeps its previous state
    And "~/.cache/osbuild-progress/viewer.log" contains "tinybot" and "line too long"
