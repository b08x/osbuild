# Plan — image-builder realtime progress module (Ruby)

## Approach

A stdlib-only local gem `osbuild_progress` (gems/osbuild_progress/) holds the `--progress verbose` text parser, the JSON Lines writer, the record schema, and the `osbuild-progress-parse` CLI. A Ruby Ansible module `osbuild_image_build` (ansible_module base class, system Ruby, become) runs `image-builder build` as argv, feeds its output to the gem, and returns the agreed result contract. `build.yml` launches it async (poll: 0) and a recursive `build_poll.yml` prints one progress line per poll. The manual script pipes through the parser CLI. A controller-side Bubble Tea viewer (`bin/osbuild-progress`, lib/osbuild_progress_viewer/) shows multi-host panels. Execution follows the Rubyist route: specifier → implementer → cleaner → hardener → verifier.

Cross-cutting decisions:
- Logging: the JSON Lines progress file is the structured log; the module itself writes nothing else (stdout belongs to exit_json). Viewer: stdlib `Logger` to `~/.cache/osbuild-progress/viewer.log`, never stdout (Bubble Tea owns the terminal).
- Errors: raise inside the gem; the module rescues at its boundary and calls fail_json; the viewer renders per-panel error states (ssh drop, missing file) and does not exit.
- Config: module reads only its params; viewer reads `inventory/hosts.yml` and CLI flags at call time; no env vars at class-load time.

Pinned contract (shared by gem, module, CLI, poll task, viewer):
`ProgressRecord = {ts: ISO8601 String, event: "phase"|"stage"|"log"|"result", phase: "depsolve"|"manifest"|"build"|"export"|nil, pipeline: String|nil, stage: String|nil, step: Integer|nil, total: Integer|nil, elapsed_s: Integer, message: String|nil}`; result records add `status: "FINISHED"|"FAILED", image_path: String|nil, exit_code: Integer`.

## Steps

0. **Baseline** (orchestrator). The analysis gems (decode, bake, rubydex) are already in the Gemfile. Record `git rev-parse HEAD` and a content-hash snapshot. The tree is already dirty: Gemfile, README, CHANGELOG, SKILL.md.
   - Verify: snapshot file exists.

1. **Fixture capture** (manual, on gir, before implementation). Run one real `image-builder build … --progress verbose --with-buildlog` (success) and one with a nonexistent package in the blueprint (failure). Save stdout+stderr with `ts` prefixes to `spec/fixtures/image_builder/{success,failure}.log`. This is the only ground truth for the parser regexes.
   - Verify: both files are non-empty, and the failure capture ends with a non-zero exit, recorded in `*.exit`.

2. **specifier** (SKILLS: none). Gherkin under `features/` covering every fact; a STRIDE misuse set (argv injection through `extra_repos`/`blueprint`, symlink clobbering on `current.progress.jsonl`, a world-readable progress file under `/var/tmp`); a QA procedure for the manual-qa fact; the export-to-image_path rule as observed in the fixtures.
   - Verify: `bundle exec cucumber --dry-run`. **Checkpoint: user approves the scenarios.**

3. **implementer** (SKILLS: scaffold, tui). Order:
   - a. `bundle add rspec cucumber bubbletea bubbles --group …`
   - b. Gem skeleton plus `Parser` (fixture → ProgressRecord stream), `Writer` (append, flush, symlink swap via temp link + rename) and the `osbuild-progress-parse` exe (passes input through to stdout, keeps exit status in `$?` semantics).
   - c. `roles/osbuild/library/osbuild_image_build`: Virtus attributes and validations from the module-params fact; `Open3.popen3` argv; tails; `stages[]` durations; check mode via `_ansible_check_mode`; `fail_json` on non-zero.
   - d. `install.yml`: dnf packages; `community.general.gem` for virtus and ansible_module; `gem build` on the controller (`delegate_to: localhost`, `run_once`), then `copy` + `community.general.gem gem_source:` for osbuild_progress.
   - e. `build.yml` async + `build_poll.yml` recursion. Replace `find` with `image_path`. Keep the rescue block, now reading the module fields.
   - f. `image-builder-build.sh.j2`: `set -o pipefail`, pipe to `osbuild-progress-parse --file … --link …`.
   - g. `defaults/main.yml`: `osbuild_progress_interval: 30`.
   - h. Viewer: `bin/osbuild-progress` plus `lib/osbuild_progress_viewer/` (inventory reader, local and ssh sources, model update/view, panels).
   - i. RSpec plus Cucumber with a stub `image-builder` (fixture replay) on PATH, running `ansible-playbook -i localhost,` with `ansible_connection=local`.
   - j. README record-schema section.
   - Verify: `bundle exec rspec`, `bundle exec cucumber`, `ruby -c` on the module, `cd gems/osbuild_progress && gem build`, `ansible-playbook --syntax-check playbooks/build.yml`.

4. **cleaner** (SKILLS: none). Bring the parser, module and viewer model under the CRAP threshold.
   - Verify: simplecov + `rubocop` complexity cops.

5. **hardener** (SKILLS: none). Mutation testing on the parser and writer (mutant); `bundler-audit` on the root Gemfile.
   - Verify: mutant report shows surviving mutants killed or justified; `bundle exec bundler-audit check`.

6. **verifier** (fresh context). Zeitwerk is not applicable (no Zeitwerk loader). Run cucumber, rubocop and the SIFT audit; packwerk is not applicable.
   - Verify (orchestrator, independently): `bundle exec rspec && bundle exec cucumber && bundle exec rubocop && ansible-lint roles/osbuild/tasks/build.yml roles/osbuild/tasks/build_poll.yml roles/osbuild/tasks/install.yml`, plus `git diff --stat -- roles/osbuild/tasks/bootc.yml` (empty).

7. **Manual QA** (user). A real playbook run against `builder` (gir + tinybot) with `bundle exec bin/osbuild-progress` open in a second terminal. Check the poll lines, both panels, the result banners, and `current.progress.jsonl` on each host.

## Risks / open questions

- **The verbose text format is undocumented.** The parser depends on the step 1 fixtures; an image-builder upgrade can change it. Mitigation: the parser emits `event: log` for any line it does not recognize, and never raises on unknown input.
- **`--arch`:** the script template passes `--arch {{ osbuild_arch }}`, but build.yml and the agreed module params do not. Currently out of scope; adding an `arch` param later is a one-line change.
- **System Ruby gem loading under `become`:** sudo's `secure_path` and root's `GEM_PATH` must include `/usr/local/share/gems`. Fedora's default includes it; to verify on tinybot, run `sudo ruby -e 'require "ansible_module"; require "osbuild_progress"'`.
- **Recursive include depth:** up to ~480 iterations for a 4h timeout at 30s. If ansible-core 2.18 slows down at that depth, raise `osbuild_progress_interval`.
- **virtus 2.0.0 is discontinued.** It is accepted as an ansible_module dependency. Watch for deprecation warnings on Ruby 3.4.
- **Progress file under /var/tmp written by root:** create it with mode 0644 and replace the symlink atomically, so nobody can redirect writes through a pre-planted symlink (a STRIDE scenario).
- **ssh tail from the viewer** needs non-interactive key auth to tinybot. If auth fails, the panel shows an error state.
