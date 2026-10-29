# Plan — justfile-build-recipes

## Solution approach

One root `Justfile` (just 1.46) is the single command interface for builds, tests, package
tracking and controller setup. Playbook recipes run on one builder (`host`, default `tinybot`)
and build inside the play (`-e osbuild_only_generate=false`); the role's async poll loop
(`roles/osbuild/tasks/build_poll.yml`) prints progress lines, and `become` handles privilege.
Helper logic that is more than one line (intent resolution, `intent.name` lookup, schema
validation) lives in `[script('bash')]` / `[script('python3')]` recipes inside the Justfile,
so no new script files are added. The composer workflow is deleted in the same change set.

Justfile settings:

```just
set shell := ["bash", "-euo", "pipefail", "-c"]
set positional-arguments := false
host   := env("OSBUILD_HOST", "tinybot")
python := ".venv/bin/python"
out    := "/var/tmp/osbuild-images"
```

## Ordered steps

### 1. Controller dependencies (facts 23–26)
Files: `requirements.yml`, `Justfile`.
- Add `containers.podman` (`>=1.10.0`) to `requirements.yml`.
- `[group('setup')] setup`: `[ -d .venv ] || python3 -m venv .venv`; `{{python}} -m pip install -r requirements.txt`;
  `.venv/bin/ansible-galaxy collection install -r requirements.yml`; ruby check
  (`ruby -e 'print RUBY_VERSION'` == `cat .ruby-version`, else exit 1 with
  "install Ruby via ~/.config/yadm/bootstrap.d"); `bundle install`. Ruby check runs before `bundle install`.
- `[group('setup')] doctor`: loop over `bats shellcheck ansible-lint rsync ssh vagrant ksvalidator`,
  print `found <path>` / `missing`; always exit 0.

Verify: `just setup && just setup` (exit 0 both); `grep -n containers.podman requirements.yml`;
`RBENV_VERSION=3.3.0 just setup` style mismatch (or temporary `.ruby-version` copy in a scratch worktree) → exit 1 with
yadm message; `just doctor; echo $?` → 0; `git status --porcelain` unchanged after `doctor`.

### 2. Intent resolution and listing (facts 4, 5)
File: `Justfile`.
- Private recipe `_resolve intent` (bash script): if `-f {{intent}}` print it; elif
  `profiles/{{intent}}.yml`; elif `profiles/examples/{{intent}}.yml`; else print
  "unknown intent: X" + `just intents` output to stderr, exit 1.
- `[group('build')] intents`: list `profiles/*.yml` as `local`, `profiles/examples/*.yml` as `example`.
- Private `_intent-name file`: `{{python}} -c` yaml load → `intent.name`.

Verify: `just _resolve fedora-44-workstation` → `profiles/examples/fedora-44-workstation.yml`;
`just _resolve profiles/examples/fedora-43-workstation.yml` → same path;
`just _resolve does-not-exist; echo $?` → 1 and stderr lists names; `just intents | grep -c example` → 13.

### 3. Build recipes (facts 2, 3, 6–9, 11, 12, 13)
File: `Justfile`. Each in `[group('build')]`, signature `name *args`:

| Recipe | Command |
|---|---|
| `iso intent *args` | `ansible-playbook playbooks/build.yml --limit {{host}} -e @$(just _resolve {{intent}}) -e osbuild_only_generate=false {{args}}` |
| `bootc *args` | `ansible-playbook playbooks/osbuild.yml --limit {{host}} {{args}}` |
| `qcow2 *args` | `ansible-playbook playbooks/osbuild.yml --limit {{host}} -e osbuild_build_bootc=false -e osbuild_image_type=qcow2 -e osbuild_only_generate=false {{args}}` |
| `cuda-container *args` | `ansible-playbook playbooks/osbuild-rocky-cuda-container.yml --limit {{host}} -e osbuild_only_generate=false {{args}}`, then `ssh -o BatchMode=yes {{host}} 'podman load -i /var/tmp/osbuild-images/rocky-10-2-cuda-container-<newest>.tar \| podman tag … localhost/rocky-10-2-cuda-container:<commit>'` (mirrors `image-builder-build.sh.j2:107-110`; filename and tag taken from the play's `osbuild_output_filename` / `osbuild_container_tag`) |
| `vagrant *args` | `ansible-playbook playbooks/osbuild-fedora44-vagrant.yml --limit {{host}} -e osbuild_only_generate=false {{args}}` |

- Recipes are non-interactive: no `--ask-become-pass`, no `[confirm]`; `ANSIBLE_FORCE_COLOR` left default.
- `iso` resolves the intent before invoking Ansible so an unknown intent exits 1 without starting a play.
- Artifact path (fact 13) is printed by the role's final summary (`Output File:` in
  `roles/osbuild/tasks/build.yml:172`); no extra Justfile code.

Verify (automated, no build executed):
- `just --dry-run iso fedora-44-workstation 2>&1` contains `playbooks/build.yml`, `--limit tinybot`,
  `-e @profiles/examples/fedora-44-workstation.yml`, `osbuild_only_generate=false`.
- `OSBUILD_HOST=gir just --dry-run bootc 2>&1 | grep -- '--limit gir'`; `just host=gir --dry-run bootc` same.
- `just --dry-run qcow2`, `cuda-container`, `vagrant` contain their playbook path and extra vars; `cuda-container` dry-run also shows `podman load` over `ssh`.
- `just --dry-run iso fedora-44-workstation -e foo=bar | grep -- '-e foo=bar'`; `just --dry-run bootc --check | grep -- --check`.
- Exit-code propagation: `just host=nonexistent-host bootc; echo $?` → non-zero, no prompt (run with `</dev/null`).
- `just iso fedora-44-workstation --syntax-check` (real Ansible, no build) → exit 0.

### 4. Builder access, fetch, vagrant-add (facts 10, 14, 15)
Files: `Justfile`, `.gitignore`.
- `[group('build')] check-host`: `ssh -o BatchMode=yes {{host}} true` → "ssh"; `ssh ... sudo -n true` → "sudo";
  `ssh ... command -v image-builder` → "image-builder"; first failure prints `check-host: <check> failed on <host>` and exits 1.
- `[group('build')] fetch target`: if `_resolve` succeeds use `_intent-name`, else use `target` literally
  (needed for the Vagrant box, which has no intent: `fedora-44-vagrant-minimal`);
  `mkdir -p dist && rsync -av --progress {{host}}:{{out}}/<name>-* dist/`.
- `[group('build')] vagrant-add: (fetch "fedora-44-vagrant-minimal")` then
  `RBENV_VERSION=system vagrant box add --force --name syncopated/fedora44-minimal $(ls -t dist/fedora-44-vagrant-minimal-*.box | head -1)`.
- Add `/dist/` to `.gitignore`.

Verify: `git check-ignore dist/x`; `just --dry-run fetch fedora-44-workstation` shows
`tinybot:/var/tmp/osbuild-images/fedora-44-workstation-*`; `just --dry-run vagrant-add` shows the fetch
dependency then `RBENV_VERSION=system vagrant box add --force --name syncopated/fedora44-minimal`;
`just host=nonexistent-host check-host; echo $?` → 1 with `ssh failed`; `just check-host` against tinybot (manual).

### 5. Lint and test recipes (facts 16–20)
File: `Justfile`.
- `[group('test')] validate-intents` (python script): for each `profiles/examples/*.yml`, `jsonschema.validate`
  against `schema/intent.schema.json` (YAML schema file loaded with PyYAML); exit 1 on first failure, naming the file.
- `[group('test')] lint`: `ansible-lint`; `bundle exec rubocop`; `shellcheck` on every `git ls-files` entry whose first line is a
  `sh`/`bash` shebang (`*.j2` excluded; resolves to `roles/osbuild/files/firstboot/*`, `roles/osbuild/files/scripts/*.sh`,
  test stubs, `tests/vm/run-install-test.sh`, `tests/build-b08x-f44.sh`); `just validate-intents`.
- `test-py`: `{{python}} -m pytest tests/`. `test-bats`: `bats -r roles/osbuild/tests/`.
  `test-role`: `for f in roles/osbuild/tests/validate_*.yml; do ansible-playbook -i roles/osbuild/tests/inventory "$f"; done`
  (the kickstart one receives `-e ksvalidator=$(command -v ksvalidator)` when present).
  `test-ruby`: `bundle exec rspec`. `test-features`: `bundle exec cucumber`.
- `test: test-py test-bats test-role test-ruby test-features`.
- `ci-lint: lint` + `just --fmt --check --unstable` + `_check-list` (asserts every expected recipe name is in
  `just --summary` and none contains `composer`).
- `ci-test: test`. Dependencies run sequentially; the first failing dependency stops just with non-zero exit.
- `test-manifest`: `SYNCOPATED_MANIFEST_TESTS=1 {{python}} -m pytest tests/test_manifest.py`.
  `test-vm iso`: `SYNCOPATED_VM_ISO={{iso}} {{python}} -m pytest tests/test_vm_install.py -s`.
  `mutant`: `bundle exec mutant run`.

Verify: `just ci-lint; echo $?`; `just ci-test; echo $?`; `just --show test` and `just --show ci-test`
contain no `test-manifest`, `test-vm`, `mutant`; break one example intent in a scratch copy → `validate-intents` exit 1.

### 6. Package tracker recipes (facts 21, 22)
File: `Justfile`, `[group('pkg')]`.
- `pkg *args`: `{{python}} scripts/package_tracker.py {{args}}`.
- `pkg-tui`: `just pkg tui`. `pkg-search name`: `just pkg search {{name}}`.
- `pkg-verify target component=""`: `just pkg verify --target {{target}}/x86_64 {{component}}`
  (target accepted as `rocky/10` or `rocky/10/x86_64`).
- `pkg-verify-all`: loop over the 5 targets, collect failures, exit 1 if any failed.

Verify: `just --dry-run pkg list --target rocky/10/x86_64`; `just pkg list --target rocky/10/x86_64` exit 0;
`just pkg-search nvidia` exit 0; `just --summary | tr ' ' '\n' | grep -E '^pkg-(add|remove)$'` → empty.

### 7. Remove composer (fact 27)
Files: `composer_cli.yml`, `playbooks/composer_cli.yml`, `roles/composer_cli/` (deleted);
`AGENTS.md:52`, `README.md:88,96,97,489-~510` (edited).
Verify: `git grep -n composer_cli -- ':!CHANGELOG.md' ':!goals/'` → empty; `ansible-lint` still passes.

### 8. Documentation (fact 28)
Files: `AGENTS.md` (Quick Commands, Building Images), `README.md` (build sections).
Add the `just` recipe for each scenario next to the existing `ansible-playbook` line; document `host`/`OSBUILD_HOST`,
`setup`, `doctor`, `ci-lint`, `ci-test`. Verify: manual read; `grep -c 'just ' AGENTS.md README.md` > 0.

### 9. Acceptance (facts 1, 29, 30)
- `just` (no args) → `just --list` grouped `[build] [pkg] [setup] [test]`.
- `git status --porcelain | grep -E '\.gitlab-ci\.yml|\.github/'` → empty.
- Manual: `just check-host && just iso fedora-44-workstation` on tinybot; output contains `Output File: /var/tmp/osbuild-images/…iso`.

## Risks and open questions

1. **Shellcheck target set — resolved:** lint by sh/bash shebang over tracked files, `*.j2` excluded (fact 16 revised).
2. **CUDA container in-play gap — resolved: option (b).** The recipe runs `podman load` + `podman tag` on the builder over SSH after the play (fact 8 revised). Open detail: the recipe must read the archive filename and tag; plan is to pass them from the playbook's vars (`osbuild_output_filename`, `osbuild_container_tag`) via `ansible-inventory`/`-e` or a `ls -t` of the newest `rocky-10-2-cuda-container-*` archive.
3. **Vagrant in-play output.** The module's image search (`*.box` included in the script's find) must be
   confirmed for the in-play path; verified only by a real `just vagrant` run.
4. **Passwordless become on tinybot** is a precondition for unattended runs; `check-host` detects it but
   does not configure it.
5. **Existing suite health.** `ci-test` wraps suites as they exist; any pre-existing failure in
   `test-role`/`test-features`/`rubocop` surfaces as a red `ci-test` and is reported, not fixed, by this goal.
6. **`validate_repo_preflight.yml` / `validate_build_modes.yml`** use host1–host4 with local connection;
   they run on the controller and need `become` only if the playbooks request it — confirm on first `test-role` run.
