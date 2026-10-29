# Controller-side viewer: bin/osbuild-progress [HOST] [--file PATH] [--exit-on-done]
# Bubble Tea owns the terminal. The viewer logs with stdlib Logger to
# ~/.cache/osbuild-progress/viewer.log and never to stdout.
# It reads inventory/hosts.yml and CLI flags at call time; no env vars at load time.
#
# Model-level scenarios drive the viewer model's update/view directly with
# messages (record lines, source errors, key presses) and assert on the
# rendered view text with ANSI styling removed.
# Process-level scenarios run the binary in a pseudo-terminal (stdlib PTY)
# with HOME set to a temporary directory.

@viewer
Feature: Multi-host live progress viewer
  As an operator building on gir and tinybot at once
  I want one terminal view with a panel per builder host
  So that I can see every build's phase, stage and outcome without logging in

  Background:
    Given an inventory file with:
      """
      all:
        children:
          builder:
            hosts:
              gir:
                ansible_connection: local
                ansible_host: 192.168.41.10
              tinybot:
                ansible_host: 192.168.41.11
      """

  @fact-viewer-cli
  Scenario: The Gemfile carries the TUI gems
    Then the Gemfile declares "bubbletea", "bubbles" and "ratatui_ruby"
    And `bundle exec ruby -e 'require "bubbletea"; require "bubbles"'` exits with status 0

  @fact-viewer-cli
  Scenario: --help documents the arguments
    When I run `bundle exec bin/osbuild-progress --help`
    Then the command exits with status 0
    And stdout contains "[HOST]", "--file PATH" and "--exit-on-done"

  @fact-viewer-cli
  Scenario: An unknown HOST is rejected before the TUI starts
    When I run `bundle exec bin/osbuild-progress nosuchhost`
    Then the command exits with a non-zero status
    And stderr contains "nosuchhost"
    And stderr contains "builder"

  @fact-viewer-hosts
  Scenario: With no HOST there is one panel per builder host
    When the viewer model is built with no HOST
    Then it has 2 panels titled "gir" and "tinybot" in that order

  @fact-viewer-hosts
  Scenario: A HOST argument limits the view to that host
    When the viewer model is built with HOST "tinybot"
    Then it has 1 panel titled "tinybot"

  @fact-viewer-hosts
  Scenario: A local-connection host is read from the local file
    When the viewer model is built with no HOST
    Then the source for "gir" reads the local file "/var/tmp/osbuild-logs/current.progress.jsonl"
    And the source for "gir" spawns no process

  @fact-viewer-hosts
  Scenario: A remote host is followed with ssh tail -F as an argv array
    When the viewer model is built with no HOST
    Then the source for "tinybot" spawns the argv:
      | ssh                                          |
      | -o                                           |
      | BatchMode=yes                                |
      | --                                           |
      | 192.168.41.11                                |
      | tail                                         |
      | -n                                           |
      | +1                                           |
      | -F                                           |
      | /var/tmp/osbuild-logs/current.progress.jsonl |
    And the source is spawned without a shell

  @fact-viewer-hosts
  Scenario: --file overrides the path read for every panel
    When the viewer model is built with HOST "gir" and --file "/tmp/x.progress.jsonl"
    Then the source for "gir" reads the local file "/tmp/x.progress.jsonl"

  @fact-viewer-panel
  Scenario: A panel shows the build header, phase, progress, stage, elapsed time and recent log lines
    Given the viewer model has panel "gir"
    When panel "gir" receives the records from the module run of fixture "success" up to the 4th "stage" record and 6 log lines after it
    Then the "gir" panel view contains "fixture-ok", "fedora-43" and "qcow2"
    And the "gir" panel view contains "build" as the phase
    And the "gir" panel view contains "os" and "org.osbuild.rpm" with a spinner frame
    And the "gir" panel view contains a progress bar for step 4
    And the "gir" panel view contains an elapsed time in "<m>m<ss>s" form
    And the "gir" panel view shows exactly the last 5 log messages

  @fact-viewer-panel
  Scenario: A step with a known total draws a proportional bar
    Given the viewer model has panel "gir"
    When panel "gir" receives a "stage" record with step 10 and total 40
    Then the "gir" panel progress bar is 25 percent filled

  @fact-viewer-panel
  Scenario Outline: The result record shows a coloured banner
    Given the viewer model has panel "gir"
    When panel "gir" receives a "result" record with status "<status>" and exit_code <exit>
    Then the "gir" panel view contains a "<colour>" banner with text "<status>"

    Examples:
      | status   | exit | colour |
      | FINISHED | 0    | green  |
      | FAILED   | 1    | red    |

  @fact-viewer-panel
  Scenario: A new build behind the same progress file clears the previous build's result
    Given the viewer model was built with --exit-on-done and has panels "gir" and "tinybot"
    When panel "gir" receives a header record for blueprint "fixture-fail"
    And panel "gir" receives a "log" record whose message is "missing packages"
    And panel "gir" receives a "result" record with status "FAILED" and exit_code 1
    And panel "gir" receives a header record for blueprint "fixture-ok"
    And panel "tinybot" receives a "result" record with status "FINISHED" and exit_code 0
    Then the "gir" panel view contains "fixture-ok"
    And the "gir" panel view does not contain "fixture-fail"
    And the "gir" panel view does not contain "FAILED"
    And the "gir" panel view does not contain "missing packages"
    And the model has not returned a quit command

  @fact-viewer-panel
  Scenario: A dropped ssh connection shows an error state in that panel only
    Given the viewer model has panels "gir" and "tinybot"
    When the "tinybot" source reports "connection closed" with exit status 255
    Then the "tinybot" panel view contains "connection closed"
    And the "gir" panel view does not contain "connection closed"
    And the model has not returned a quit command
    And "~/.cache/osbuild-progress/viewer.log" contains "tinybot" and "connection closed"

  @fact-viewer-panel
  Scenario: A missing progress file shows a waiting state, not an exit
    Given the viewer model has panel "gir" reading a path that does not exist
    When the viewer model ticks
    Then the "gir" panel view contains "waiting for"
    And the model has not returned a quit command

  @fact-viewer-panel
  Scenario: The viewer never writes log output to stdout
    When I run `bundle exec bin/osbuild-progress gir --file /nonexistent.progress.jsonl` in a pseudo-terminal and press "q" after 1 second
    Then the terminal output does not contain "INFO" or "ERROR" or "WARN"
    And "~/.cache/osbuild-progress/viewer.log" exists

  @fact-viewer-exit
  Scenario: q quits
    Given the viewer model has panels "gir" and "tinybot"
    When the viewer model receives the key "q"
    Then the model returns a quit command

  @fact-viewer-exit
  Scenario: q quits the running process
    When I run `bundle exec bin/osbuild-progress gir --file /nonexistent.progress.jsonl` in a pseudo-terminal and press "q" after 1 second
    Then the process exits with status 0 within 3 seconds

  @fact-viewer-exit
  Scenario: --exit-on-done quits once every panel has a result record
    Given the viewer model was built with --exit-on-done and has panels "gir" and "tinybot"
    When panel "gir" receives a "result" record with status "FINISHED" and exit_code 0
    Then the model has not returned a quit command
    When panel "tinybot" receives a "result" record with status "FAILED" and exit_code 1
    Then the model returns a quit command

  @fact-viewer-exit
  Scenario: --exit-on-done ends the process on a finished progress file
    Given a progress file written by the module run of fixture "success"
    When I run `bundle exec bin/osbuild-progress gir --file <that file> --exit-on-done` in a pseudo-terminal
    Then the process exits within 10 seconds

  # ---------------- STRIDE: controller -> host ssh, and remote file -> terminal ----------------

  @stride @stride-elevation-of-privilege @stride-tampering
  Scenario: An ansible_host that looks like an ssh option is refused
    Given the inventory host "tinybot" has ansible_host "-oProxyCommand=touch /tmp/osbuild-pwned"
    When the viewer model is built with no HOST
    Then the "tinybot" panel view contains "invalid ansible_host"
    And no ssh process was spawned for "tinybot"
    And "/tmp/osbuild-pwned" does not exist

  @stride @stride-spoofing
  Scenario: Host key checking is never disabled
    When the viewer model is built with no HOST
    Then the argv for "tinybot" does not contain "StrictHostKeyChecking=no"
    And the argv for "tinybot" does not contain "UserKnownHostsFile=/dev/null"
    And the argv for "tinybot" contains "BatchMode=yes"

  @stride @stride-tampering
  Scenario: Terminal escape sequences in remote records are not rendered
    Given the viewer model has panel "tinybot"
    When panel "tinybot" receives a "log" record whose message is "ok \e]0;owned\a\e[2J done"
    Then the "tinybot" panel view source contains no ESC or BEL bytes from the message
    And the "tinybot" panel view contains "ok" and "done"

  @stride @stride-dos @stride-tampering
  Scenario Outline: Malformed remote lines are logged and skipped
    Given the viewer model has panel "tinybot"
    When panel "tinybot" receives the raw line <line>
    Then no exception is raised
    And the "tinybot" panel keeps its previous state
    And "~/.cache/osbuild-progress/viewer.log" contains "tinybot"

    Examples:
      | line                                   |
      | "not json"                             |
      | "{\"event\":\"stage\",\"step\":\"x\"}" |
      | "[1,2,3]"                              |
