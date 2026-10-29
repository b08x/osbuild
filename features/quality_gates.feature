@gates
Feature: Test and lint gates
  As a maintainer
  I want the parser, module, CLI and viewer covered by specs and lint
  So that an image-builder upgrade or a refactor is caught before a four-hour build

  @fact-specs
  Scenario: RSpec covers the parser, module, parser CLI and viewer model
    When I run `bundle exec rspec --format json`
    Then the command exits with status 0
    And the run has examples whose file paths include:
      | spec/osbuild_progress/parser_spec.rb         |
      | spec/osbuild_image_build_module_spec.rb      |
      | spec/osbuild_progress/cli_spec.rb            |
      | spec/osbuild_progress_viewer/model_spec.rb   |
    And the parser examples read "spec/fixtures/image_builder/success.log" and "spec/fixtures/image_builder/failure.log"

  @fact-specs
  Scenario: Cucumber drives ansible-playbook on localhost against the stub
    When I run `bundle exec cucumber --tags "@playbook or @progress-file"`
    Then the command exits with status 0
    And scenarios tagged "@fact-poll-line", "@fact-module-failure" and "@fact-jsonl-path" ran and passed

  @fact-lint
  Scenario: rubocop passes on all new Ruby code
    When I run `bundle exec rubocop gems/osbuild_progress roles/osbuild/library/osbuild_image_build bin/osbuild-progress lib/osbuild_progress_viewer features spec`
    Then the command exits with status 0

  @fact-lint
  Scenario: ansible-lint passes on the changed task files
    When I run `ansible-lint roles/osbuild/tasks/build.yml roles/osbuild/tasks/build_poll.yml roles/osbuild/tasks/install.yml`
    Then the command exits with status 0
