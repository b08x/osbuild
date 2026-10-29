# README.md documents the ProgressRecord schema shared by the gem, module, CLI,
# poll task and viewer (plan step 3j). No trust-boundary crossing.

@docs
Feature: README documents the progress record schema
  As someone writing another consumer of the progress file
  I want the record fields written down next to the code
  So that I do not have to read the parser to know the format

  @fact-jsonl-records
  Scenario: README.md has a progress record schema section with every field
    Then "README.md" has a heading containing "Progress record schema"
    And that section names each of the fields:
      | ts         |
      | event      |
      | phase      |
      | pipeline   |
      | stage      |
      | step       |
      | total      |
      | elapsed_s  |
      | message    |
      | status     |
      | image_path |
      | exit_code  |
    And that section lists the event values "phase", "stage", "log" and "result"
    And that section lists the phase values "depsolve", "manifest", "build" and "export"
    And that section names the path "{{ osbuild_log_dir }}/current.progress.jsonl"

  @fact-fixtures
  Scenario: The captured fixtures exist with their exit codes
    Then "spec/fixtures/image_builder/success.log" is not empty
    And "spec/fixtures/image_builder/failure.log" is not empty
    And "spec/fixtures/image_builder/success.exit" contains "0"
    And "spec/fixtures/image_builder/failure.exit" contains "1"
