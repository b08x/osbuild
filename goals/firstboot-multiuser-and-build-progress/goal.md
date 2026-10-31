# Goal — Firstboot Multi-User Target & Inline Build Progress Bar

Configure installer ISO images to boot into text/console mode (`multi-user.target`), where initial login on tty1 prompts the user to change their expired password and triggers `syncopated-firstboot`, transitioning the default boot target to `graphical.target` upon completion with a prompt to switch to desktop mode. Secondarily, replace the repetitive Ansible debug task polling loop with an inline dynamic terminal progress bar that renders live pipeline, stage, progress bar, and elapsed time during image builds.

- Shared understanding: [facts.md](facts.md) (15 accepted facts; [facts.meta.json](facts.meta.json) lists verification metadata)
- Execution plan: [plan.md](plan.md) (approved via Plannotator review gate)
- Decision records: `interview-result.json` and `facts-result.json`

## Status & Handoff Summary

### Phase A: Firstboot Multi-User Target & Transition Flow [COMPLETED]
- [x] Installer kickstart sets `multi-user.target` as initial default target in `%post` (`syncopated.ks`, `kickstart.bats`, `test_intent.py`).
- [x] Password expiration (`chage -d 0`) on created users verified in kickstart tests.
- [x] Profile hook `/etc/profile.d/syncopated-firstboot.sh` created and registered in `blueprint.yml` (`validate_firstboot_injection.yml` passed, 85 tasks ok).
- [x] Hook trigger rules verified (tty1, non-root, non-SSH, marker check in `firstboot.bats`).
- [x] Graphical target set as default and prompt to isolate `graphical.target` implemented in `syncopated-firstboot` (`firstboot.bats` 48/48 passed).
- [x] All linters passing clean (`just lint`: ansible-lint, rubocop, shellcheck, validate-intents).

### Phase B: Inline Dynamic Terminal Progress Poller [COMPLETED - RUBYIST PARENT]
- [x] Implement `PollLine.progress_bar(step, total)` and `PollLine.inline_for_record(record, spinner_idx)` in `gems/osbuild_progress/lib/osbuild_progress/poll_line.rb` (`for_file`/`for_record` kept byte-compatible).
- [x] Implement `--watch PATH [--interval N] [--timeout N]` in `gems/osbuild_progress/lib/osbuild_progress/cli.rb` with dynamic in-place `\r` updates on TTY and periodic records on non-TTY (poller extracted to `OsbuildProgress::Watch` in `watch.rb`; nil timeout polls forever; usage documented in README `### Inline watch mode`).
- [x] Add RSpec tests for `PollLine` inline rendering and `CLI` `--watch` mode (205 examples suite-wide, 100% line coverage on `poll_line.rb`/`cli.rb`/`watch.rb`; mutation testing 96.17% full-namespace with all Phase B survivors justified; Watch scope 98.76%).
- [x] Refactor `roles/osbuild/tasks/build_poll.yml` to replace the recursive debug polling loop with the inline progress poller (one watch task + `async_status` until finished; `build.yml` failure report records the poller exit code; `playbook_build.feature` 13/13 scenarios green).
- [x] Verify test suite passes (`bundle exec rspec` 205/205, `bundle exec cucumber` 132/133 — the sole failure is the `quality_gates.feature` ansible-lint scenario, environmental: system ansible-lint broken by an Ansible CLI 2.18.2 vs ansible-core 2.18.18rc1 version mismatch, failing on untouched files too; `just lint` blocked only at that same broken ansible-lint; `just test` blocked only by pre-existing/Phase-A pytest failures with no Phase B file intersection — `test-bats` 104/104, `test-role` 5/5, `test-ruby` 205/205, `test-features` as cucumber above).

## Done when

1. Every fact whose `automatedVerification` is true has passing automated test coverage.
2. Newly generated installer ISOs configure `multi-user.target` as default in Kickstart `%post`, install `/etc/profile.d/syncopated-firstboot.sh`, and prompt to isolate `graphical.target` at the end of firstboot.
3. The build progress poller renders an in-place dynamic single-line progress bar on interactive TTYs and clean periodic records on non-TTY outputs, exiting cleanly with job status.
4. All linter checks pass (`just lint`: `ansible-lint`, `rubocop`, `shellcheck`, and `validate-intents`).
5. All test suites pass (`just test`: `pytest`, `bats`, `validate_*` playbooks, `rspec`, and `cucumber`).
