# Implementation Plan — Firstboot Multi-User Target & Inline Build Progress Bar

## Approach

This plan addresses two areas:
1. **Firstboot Multi-User & Transition Flow**: Installed systems initially boot to `multi-user.target` (configured via Kickstart `%post`). On local console login (`/dev/tty1`), PAM prompts for a new password because Kickstart marks accounts expired (`chage -d 0`). Once authenticated, a new profile hook (`/etc/profile.d/syncopated-firstboot.sh`) triggers `syncopated-firstboot`. Upon completing setup, `syncopated-firstboot` sets `graphical.target` as default and prompts the user to isolate to graphical mode immediately (or reboot if updates require it).
2. **Inline Dynamic Build Progress Bar**: Replace the recursive Ansible debug task polling loop (`build_poll.yml` calling itself) with an inline progress polling mechanism that updates a single terminal line dynamically in place (`\r`) on interactive TTYs, while maintaining clean periodic log lines for non-TTY/CI environments and returning proper job results to the playbook.

---

## Ordered Steps

### Step 1: Kickstart Default Target Configuration [COMPLETED]
- **Files**:
  - `roles/osbuild/files/kickstart/syncopated.ks`
  - `roles/osbuild/templates/kickstart.toml.j2`
- **Changes**:
  - In `syncopated.ks` `%post` section, add `systemctl set-default multi-user.target || true` so newly installed systems boot into text/console mode.
  - In `templates/kickstart.toml.j2`, ensure rendered kickstarts include `systemctl set-default multi-user.target`.
- **Verification**:
  - `bats roles/osbuild/tests/kickstart/kickstart.bats` (PASSED: 25/25)
  - `python3 -m pytest tests/test_intent.py` (PASSED: 16/16)

### Step 2: Firstboot Profile.d Shell Hook [COMPLETED]
- **Files**:
  - `roles/osbuild/files/firstboot/syncopated-firstboot.sh` (new)
  - `roles/osbuild/tasks/blueprint.yml`
- **Changes**:
  - Create `syncopated-firstboot.sh` to run when:
    - Shell is interactive (`[[ $- == *i* ]]`)
    - Terminal is `/dev/tty1` (`[[ $(tty 2>/dev/null) == "/dev/tty1" ]]`)
    - Not an SSH session (`[[ -z "${SSH_CONNECTION:-}" ]] && [[ -z "${SSH_TTY:-}" ]]`)
    - User is not root (`[[ ${EUID:-$(id -u)} -ne 0 ]]`)
    - Firstboot marker does not exist (`[[ ! -f "${XDG_STATE_HOME:-$HOME/.local/state}/syncopated/firstboot.done" ]]`)
    - Executes `/usr/local/bin/syncopated-firstboot`
  - Register `syncopated-firstboot.sh` in `_osbuild_firstboot_files` in `roles/osbuild/tasks/blueprint.yml` targeting `/etc/profile.d/syncopated-firstboot.sh` with mode `0644`.
- **Verification**:
  - `ansible-playbook -i roles/osbuild/tests/inventory roles/osbuild/tests/validate_firstboot_injection.yml` (PASSED: 85 tasks ok)
  - `bats roles/osbuild/tests/firstboot/firstboot.bats` (PASSED: 48/48)

### Step 3: Graphical Target Transition Prompt in Firstboot [COMPLETED]
- **Files**:
  - `roles/osbuild/files/firstboot/syncopated-firstboot`
- **Changes**:
  - Update `set_graphical_target`:
    - Executes `sudo systemctl set-default graphical.target` when display manager units are detected.
    - Prompts the user: "Default boot target is now graphical.target. Switch to graphical desktop now?" with choices `Start graphical desktop` and `Stay in console`.
    - If user chooses `Start graphical desktop`, runs `sudo systemctl isolate graphical.target`.
  - Preserve `offer_reboot` if packages were upgraded, which boots directly into the new `graphical.target`.
- **Verification**:
  - `bats roles/osbuild/tests/firstboot/firstboot.bats` (PASSED: 48/48)

### Pre-Existing Fixes & Linter Hardening [COMPLETED]
- Added `systemd-devel` package baseline to `tests/test_component_parity.py` and `tests/test_intent_parity.py` (all 7 parity tests passing).
- Corrected Ansible Galaxy platform definitions in `roles/osbuild/meta/main.yml`.
- Line-wrapped `roles/osbuild/vars/Fedora.yml:58` under 160 characters.
- Added `### Progress record schema` in `README.md` (cucumber `features/readme_schema.feature` passing).
- `just lint` (ansible-lint, rubocop, shellcheck, validate-intents) now passes with 0 violations!

### Step 4: Inline Dynamic Terminal Progress Poller [COMPLETED - RUBYIST PARENT]
- **Files**:
  - `gems/osbuild_progress/lib/osbuild_progress/poll_line.rb`
  - `gems/osbuild_progress/lib/osbuild_progress/cli.rb`
  - `gems/osbuild_progress/exe/osbuild-progress-parse`
  - `spec/osbuild_progress/poll_line_spec.rb`
  - `spec/osbuild_progress/cli_spec.rb`
  - `roles/osbuild/tasks/build.yml`
  - `roles/osbuild/tasks/build_poll.yml`
- **Specification for Rubyist Agent**:
  1. `OsbuildProgress::PollLine`:
     - Maintain existing `for_file(path)` and `for_record(record)` unchanged for backward compatibility.
     - Add `BAR_WIDTH = 20`.
     - Add `SPINNERS = ["⠋", "⠙", "⠹", "⠸", "⠼", "⠴", "⠦", "⠧", "⠇", "⠏"].freeze`.
     - Implement `progress_bar(step, total, width: BAR_WIDTH)` -> returns `"[██████████░░░░░░░░░░] 50%"`.
     - Implement `inline_for_record(record, spinner_idx: 0)`:
       - Result event: `"[build] #{text(record['status'])} exit #{text(record['exit_code'])} · #{elapsed}"`
       - Step & Total present: `"[build] #{progress_bar(step, total)} · pipeline #{text(pipeline)} · stage #{step}/#{total} #{text(stage)} · #{elapsed}"`
       - Stage present (total nil): `"[build] [#{spinner}] · pipeline #{text(pipeline)} · stage #{step} #{text(stage)} · #{elapsed}"`
       - Phase only: `"[build] [#{spinner}] · phase #{text(phase || 'starting')} · #{elapsed}"`
     - Implement `inline_for_file(path, spinner_idx: 0)` reading last complete line (returns waiting string with spinner if absent).
  2. `OsbuildProgress::CLI`:
     - Add CLI options: `--watch PATH`, `--interval SECONDS` (default 1), `--timeout SECONDS` (default nil).
     - On interactive TTY (`@stdout.tty?`): print dynamically in place using `\r#{line}\e[K` and flush. On result record, write trailing newline and return `record["exit_code"].to_i`.
     - On non-TTY (CI / redirected): print clean periodic records (`#{line}\n`) on record changes or ticks without carriage returns. On result record, return `record["exit_code"].to_i`.
     - On timeout: write `[build] timed out\n` and return 124.
  3. RSpec Tests:
     - Add unit specs in `spec/osbuild_progress/poll_line_spec.rb` and `spec/osbuild_progress/cli_spec.rb`.
  4. Ansible Integration:
     - Refactor `roles/osbuild/tasks/build_poll.yml` to invoke the inline poller rather than the recursive multi-task loop, updating `features/playbook_build.feature` and step definitions accordingly.
- **Verification**:
  - `bundle exec rspec spec/osbuild_progress/`
  - `bundle exec cucumber features/playbook_build.feature`

### Step 5: Full Test Suite & Linters
- **Files**:
  - Existing specs, feature files, and test suites
- **Changes**:
  - Update any Cucumber step definitions or BATS assertions affected by the new poller output or profile hook.
  - Run all linter and test gates.
- **Verification**:
  - `just lint` (ansible-lint, rubocop, shellcheck, validate-intents)
  - `just test` (pytest, bats, role validation, rspec, cucumber)

---

## Risks and Open Questions

1. **Terminal TTY vs Subprocess Buffering**: When Ansible executes a command or poller locally vs remotely, output buffering must be flushed (`$stdout.sync = true`) to prevent stuttering progress animations.
2. **GDM Autostart Behavior**: When switching to `graphical.target` via `systemctl isolate graphical.target`, the current console session is suspended or terminated as GDM takes over VT1/VT2. The firstboot marker must be written before isolating so that subsequent logins do not repeat setup.
