---
name: osbuild
description: "Project conventions for osbuild: single-role Ansible image-builder repo (Fedora/AlmaLinux/Rocky via image-builder+osbuild); `just` command interface; osbuild_-prefixed defaults with _osbuild_ internal facts; deep documentation of the FIRSTBOOT surface, its blueprint injection chain, ansible-pull wiring, tests, and layer boundaries — the facts AGENTS.md under-documents."
user-invocable: false
---

# Osbuild — Project Conventions

Authoritative agent reference: `AGENTS.md` at the repo root (verified accurate
against the tree as of this skill's writing). This skill records what AGENTS.md
does **not** cover — above all the FIRSTBOOT surface, which the next pipeline
phases redesign — plus scoping, verification, layer, branch, and commit facts.

## Repository Layout

Single-role repository (`roles/osbuild` is the only role):

- `roles/osbuild/` — the main role: `tasks/` (dispatcher, see below),
  `defaults/main.yml`, `vars/{AlmaLinux,Fedora,Rocky}.yml`,
  `library/` (custom modules incl. `osbuild_image_build`),
  `templates/`, `files/`, `handlers/main.yml`, `README.md` (full role
  reference, has a §First-Login Splash section), `tests/`.
- `playbooks/` — `build.yml` (intent-based ISO builder), `osbuild.yml`
  (bootc / qcow2 VM images), `osbuild-fedora44-vagrant.yml`
  (vagrant box), `osbuild-rocky-cuda-container.yml` (CUDA app container).
- Root `osbuild.yml` — 2-line shim that only
  `import_playbook: playbooks/osbuild.yml`. There is no `site.yml`/`local.yml`.
- `inventory/hosts.yml` — single inventory, `all.vars` set
  `ansible_user` from `$USER`; children: `builder` (hosts `gir`
  connection local @ 192.168.41.10, `tinybot` @ 192.168.41.11) and
  `osbuild_targets` (contains `builder`). **No `group_vars/` or `host_vars/`.**
- `profiles/` — intents: committed examples in `profiles/examples/`
  (validated against `schema/intent.schema.json`). `.gitignore` ignores
  `/profiles/*` except `profiles/examples/` and individually un-ignored
  profiles (`b08x-path-fix-f44.yml`,
  `b08x-cosmic-path-fix-f44{,-interactive}.yml`); everything else in
  `profiles/` is a local (untracked) intent.
- `roles/osbuild/files/<distro>/<major>/<arch>/components/<name>.yml` —
  component files (packages/services/repos per concern; edited only via
  `scripts/package_tracker.py`).
- `goals/` — per-goal tracking docs. Note: the bats header references
  `goals/first-boot-yadm-splash/facts.md`, but that directory is no longer
  present; the current firstboot-adjacent goal package is
  `goals/firstboot-multiuser-and-build-progress/`.
- `tests/` — pytest suite; `spec/`, `features/`, `lib/`, `gems/` — Ruby
  (RSpec/Cucumber, progress-viewer TUI); `tests/generate.yml` is the
  generate-mode play pytest drives.
- `Justfile` — the command interface (groups `build`, `pkg`, `setup`, `test`);
  `ansible.cfg` sets inventory/roles_path and `callback_result_format yaml`.

## Variable Scoping

- **Tier 2 defaults**: every public default in `roles/osbuild/defaults/main.yml`
  is prefixed `osbuild_` (e.g. `osbuild_firstboot_enabled`,
  `osbuild_output_dir: /var/tmp/osbuild-images`).
- **Internal facts**: role-internal `set_fact` names are prefixed
  `_osbuild_` (e.g. `_osbuild_firstboot_files`, `_osbuild_blueprint_file_path`,
  `_osbuild_use_components`, `_osbuild_ansible_pull_enabled`). Playbooks use
  underscore-prefixed private facts too (e.g. `_git_commit`).
- **Distro vars**: `vars/{{ ansible_distribution }}.yml` loaded via
  `include_vars` in `tasks/main.yml` (assert requires
  `ansible_os_family == RedHat` and distro in Fedora/AlmaLinux/Rocky as the
  *build host*); tests use `first_found` fallback to `Fedora.yml`.
- **Feature flags**: `osbuild_*_enabled` boolean toggles
  (`osbuild_firstboot_enabled`, `osbuild_kickstart_enabled`,
  `osbuild_flathub_enabled`, `osbuild_kickstart_sudoers`,
  `osbuild_rocky_repo_files_enabled`), consumed as `| bool` at the use site —
  never relied on as bare-YAML booleans.
- **Extra-var gotcha** (AGENTS.md documents this; verified in
  `tasks/select_build_mode.yml`): `-e` extra vars arrive as truthy strings and
  outrank `set_fact`, so the role casts with `| bool` at each use site.
- No registered-variable prefix convention is used consistently (role rarely
  `register`s; where it does, `_osbuild_` prefix).

## Conventions

### Task dispatcher and tags

- `tasks/main.yml` is an explicit dispatcher: banner debug, inline pre-flight
  asserts, then `import_tasks` of subtask files (`select_build_mode.yml` —
  tagged `always`, `blueprint.yml`, `install.yml`, `bootc.yml`, `build.yml`,
  `components.yml`, `credentials.yml`, `disk_layout.yml`, `hardening.yml`,
  `nvidia_providers.yml`, `repo_keys.yml`, `repo_preflight.yml`,
  `sources.yml`, `passlib.yml`).
- Tags: single primary role tag `osbuild` on all tasks; `always` on the mode
  selector and greeting. No `assert` tag discipline; no per-feature tags.
- Assert-heavy style: asserts inline in `tasks/main.yml` (required vars, distro
  family, component-or-static-blueprint selection) and in `tasks/blueprint.yml`
  (TOML literal-string fit, PATH hardening, splash-calls-toolchains,
  kickstart mode/`cmdline`+LUKS, no `--passphrase` leak).
  There is **no `tasks/assert.yml`** file.
- Handlers exist (`handlers/main.yml`) but the injected firstboot/kickstart
  content is written with `blockinfile` idempotence, not handlers.

### Blueprint composition conventions (`tasks/blueprint.yml`)

- Content is appended to prepared blueprints with `blockinfile` under stable
  markers: `# {mark} syncopated-firstboot`, `# {mark} syncopated-kickstart`,
  `# {mark} syncopated-sudoers` — a second run never duplicates content
  (this idempotence is load-bearing: validate playbooks prepare every
  blueprint twice).
- Everything embedded into a blueprint TOML must fit into `'''` TOML literal
  strings: an assert fails the play if any firstboot source, the rendered
  `ansible-pull.conf.j2`, or the rendered kickstart contains three
  consecutive single quotes.
- Secrets: the kickstart block is `no_log: true`; LUKS passphrases are never
  rendered; initial passwords go to
  `<output>/<blueprint>.credentials.txt` (mode 0600, `no_log`).
- Every appended blueprint gets a `tomllib`/`tomli` syntax check (exit 3 =
  no parser = skipped).
- Templates are sources, generated TOML is not edited; each TOML template
  repeats this rule in a header comment ("edit the source files, not this").

### Branch model and commit conventions (from git log, cliff.toml)

- Default branch: **`development`** (`origin/HEAD -> origin/development`);
  `main` exists; topic branches named `feature/*` and `claude/*`.
- Changelog: git-cliff (`cliff.toml`) with `conventional_commits = false`,
  emoji-tolerant parsers (`^(?:[^a-z0-9]*\s*)?feat|fix|doc|...`) — the emoji
  prefix is stripped, scope is kept. `CHANGELOG.md` is generated.
- Commits actually seen: emoji-prefixed Conventional Commits dominate —
  `✨ feat:`, `🐛 fix:`, `📝 docs:`, `🔧 chore:` — sometimes with scopes
  (`fix(firstboot): ...`, `fix(components): ...`); a minority are plain
  conventional or free-form (`Add MIT license...`, `Add eza package...`), and
  a few are multi-line with several `type(scope):` entries inside one commit.
  New commits should use `✨ feat:` / `🐛 fix:` / `📝 docs:` / `🔧 chore:`
  with optional scope.

## FIRSTBOOT Surface (redesign target — deepest facts here)

`roles/osbuild/files/firstboot/` holds **7 files**; `tasks/blueprint.yml`
bakes all 7 into every prepared blueprint (gated by `osbuild_firstboot_enabled
| bool`, default `true`) via `templates/firstboot-files.toml.j2` as
`[[customizations.files]]` TOML stanzas, using the `blockinfile` marker
`# {mark} syncopated-firstboot` (so injection is idempotent). Edit the source
files in `files/firstboot/`, never the generated TOML.

### The 7 files and their image destinations

| Source (`files/firstboot/`) | Image path | Mode | Purpose |
|---|---|---|---|
| `syncopated-firstboot` | `/usr/local/bin/syncopated-firstboot` | 0755 | The splash itself (~20 KB bash, run as logged-in user, refuses EUID 0) |
| `syncopated-firstboot-launcher` | `/usr/local/bin/syncopated-firstboot-launcher` | 0755 | XDG autostart entry point; opens a terminal running the splash |
| `syncopated-firstboot.desktop` | `/etc/xdg/autostart/syncopated-firstboot.desktop` | 0644 | XDG autostart entry (`NoDisplay=true`, delay 5, `Exec=` the launcher) |
| `syncopated-firstboot.sh` | `/etc/profile.d/syncopated-firstboot.sh` | 0644 | tty1 console trigger hook for interactive non-root non-SSH login shells on `/dev/tty1` |
| `syncopated-path.sh` | `/etc/profile.d/syncopated-path.sh` | 0644 | Deterministic PATH: `~/.local/bin:~/.cargo/bin:~/go/bin:~/.bun/bin:/usr/local/bin:/usr/bin:/bin`; explicitly excludes Linuxbrew, oneAPI, environment-modules, ad-hoc dirs; re-sources `rbenv.sh` after collation |
| `rbenv.sh` | `/etc/profile.d/rbenv.sh` | 0644 | Initializes rbenv shims in login shells (`RBENV_ROOT` defaults to `~/.rbenv`, `rbenv init -`) |
| `syncopated-toolchains` | `/usr/local/bin/syncopated-toolchains` | 0755 | Language toolchains as the user: rbenv global Ruby, uv-managed Python (+ `~/.local/bin/python3` symlink, pipx via `uv tool install`), Bun via bun.sh script (3 retries); continues on sub-step errors but exits non-zero if any failed; refuses root, requires HOME writable and rbenv or uv present |

Beside the 7, the same stanza block injects, conditionally:
- `/etc/syncopated-user.conf` (mode 0644, only when `osbuild_users | length >
  0`): `WORKSTATION_USER={{ osbuild_users[0].name }}` from
  `templates/syncopated-user.conf.j2` — read by the workstation repo's
  `local.yml` to resolve the user deterministically for non-interactive
  ansible-pull runs (kickstart creates this user with uid 1000).
- `/etc/syncopated-ansible-pull.conf` (mode 0644) from
  `templates/ansible-pull.conf.j2` only when **both** `osbuild_ansible_pull_repo`
  and `osbuild_ansible_pull_args` are non-empty (see ansible-pull wiring
  below).

### Marker / state-dir convention

- State dir: `${XDG_STATE_HOME:-$HOME/.local/state}/syncopated`; marker
  `firstboot.done` inside it, written by `write_marker()` as `date -Is`.
  The marker is **per-user** and lives in the user's state dir.
- Both the launcher and the tty1 profile hook exit early when the marker
  exists for that user; the splash itself always runs when invoked by name
  (repeatable on demand — it prints `Setup was completed before (<timestamp>).
  Running again.`).
- Splash concurrency: `flock` on
  `$XDG_RUNTIME_DIR/syncopated-firstboot.lock` (falls back to the state dir);
  a second instance warns and exits 0.

### Splash execution flow (`syncopated-firstboot` `main()`)

1. Refuses root, single-instance `flock`, prepends user tool dirs to PATH
   (`ensure_user_path`: `~/.bun/bin`, `~/go/bin`, `~/.cargo/bin`,
   `~/.local/bin`, rbenv shims), traps terminal restore.
2. ASCII-art splash (`gum` styled with a Syncopated brand palette —
   VIOLET `#7B4FE0` mark / EMBER `#D2601A` wordmark; plain fallback without
   gum), banner built from `/etc/os-release`, step list redrawn per step.
   Step return codes: `RC_OK=0`, `RC_FAILED=1`, `RC_SKIPPED=2`, recorded in
   `STEP_STATE` and drawn as ok/skipped/failed.
3. System steps (run on every login until the marker exists):
   `wait_for_network` (`nm-online -t 30`), **update** (`sudo dnf -y upgrade
   --refresh`; “Nothing to do.” means no updates, else `UPDATES_INSTALLED=1`),
   **toolchains** (`/usr/local/bin/syncopated-toolchains`, skipped if the
   binary is absent), **ansible_pull** (only when the image carries
   `/etc/syncopated-ansible-pull.conf` — see below), **target**
   (`set_graphical_target`: `sudo systemctl set-default graphical.target`
   only when a display manager (gdm/lightdm/sddm) is installed and the
   default is not already graphical; no system change otherwise).
4. Reboot offer only when updates were installed (`choose` gum prompt;
   “Reboot now” runs `sudo systemctl reboot` and **does not write the
   marker** — the splash reopens at the next login, finds nothing to do, and
   carries on).
5. Tool report (`report()`: ready/missing per `CHECK_TOOLS`.
6. Dotfiles handoff: `install_yadm` downloads yadm to `~/.local/bin` (only
   when missing; on failure prints the manual `curl` command), then
   **prints** `yadm clone --no-bootstrap $DOTFILES_URL` and `yadm bootstrap`
   — the script never runs them; that is Layer 2 (user) territory.
7. `write_marker`, completion notice, then `prompt_switch_graphical` offers
   `sudo systemctl isolate graphical.target` when a DM is installed.
- Root-privilege model: the script uses no escalated login; it calls plain
  `sudo` inline only for its individual system changes; the launcher contains
  no sudo at all and the graphical path defers to XDG autostart, tty1 to the
  profile hook. Profile-hook ordering detail
  (`syncopated-firstboot.sh`): it sources
  `/etc/profile.d/syncopated-path.sh` first because
  `syncopated-firstboot.sh` collates **before** `syncopated-path.sh` in
  `/etc/profile.d`.
- Test/env overrides (bats uses these):
  `SYNCOPATED_OS_RELEASE`, `SYNCOPATED_YADM_URL`,
  `SYNCOPATED_DOTFILES_URL` (default `https://github.com/b08x/dots.git`),
  `SYNCOPATED_CHECK_TOOLS`, `SYNCOPATED_ANSIBLE_PULL_CONF`,
  `SYNCOPATED_NO_ANIM=1`, `SYNCOPATED_PAUSE_ON_EXIT=1` (set by the launcher
  so the terminal waits for Enter before closing),
  `SYNCOPATED_FIRSTBOOT`/`SYNCOPATED_FIRSTBOOT_BIN` (launcher/hook script
  paths in tests).

### Tests exercising the firstboot surface

- **BATS**: `roles/osbuild/tests/firstboot/firstboot.bats` — 51 `@test`s,
  run by `just test-bats` = `bats -r roles/osbuild/tests/`. Test numbers map
  to “facts” in the (now-moved) `goals/first-boot-yadm-splash/facts.md`.
  Framework: per-test `bin/` with symlinks to stubs in
  `tests/firstboot/stubs/` (`git yadm curl gum sudo systemctl nm-online dnf
  ansible-pull` + `fake-terminal`, `_lib.sh`), then a symlink farm of
  `/usr/bin` minus stubbed commands; stub behavior is driven by env vars
  (`STUB_LOG`, `GUM_QUEUE`, `CURL_QUEUE`, `SUDO_RC`, `SYSTEMCTL_*`,
  `DNF_RC`, `ANSIBLE_PULL_RC`, ...). Covers: splash/banner (facts 6–10),
  yadm download + printed-commands (facts 10, 12, 18–21, incl. “launcher
  never contains sudo” and per-user markers), graphical.target transitions
  (facts 17, 24), dnf update/reboot flow (facts 24), ansible-pull
  skip/run/fail/empty-args/missing-binary, marker discipline.
  Related: `tests/kickstart/kickstart.bats` (26 tests) extracts the `%pre`
  from the kickstart template and stubs `lsblk`/`findmnt`/`blkid`/`chvt`.
- **Validation playbooks** (run by `just test-role`, which loops
  `ansible-playbook -i roles/osbuild/tests/inventory roles/osbuild/tests/validate_*.yml`;
  aggregate entry `roles/osbuild/tests/test.yml`):
  - `validate_firstboot_injection.yml`: prepares every
    static workstation blueprint **plus one component-composed render,
    twice each** (idempotence check) into
    `$TMPDIR/osbuild-firstboot-validate`, then runs
    `tests/firstboot/check_injection.py`, which requires each output to be
    valid TOML and to carry exactly one `[[customizations.files]]` entry per
    injected path with `data` byte-identical to the source. ⚠ Gap: the
    script's `INJECTED` set checks only **3 of the 7** paths
    (firstboot, launcher, desktop) and rejects any `custom-first-boot` paths;
    the other 4 (`syncopated-firstboot.sh`, `syncopated-path.sh`,
    `rbenv.sh`, `syncopated-toolchains`) are covered only indirectly by
    blueprint.yml asserts and pytest parity.
  - `validate_kickstart_injection.yml`: same prepare-twice pattern with
    `osbuild_kickstart_enabled`, plus one disabled run; checks outputs via
    `tests/kickstart/check_kickstart.py`, optional `-e ksvalidator=...`;
    asserts a blueprint with `[[customizations.user]]` is rejected
    (kickstart user-conflict assert).
- **pytest**: `tests/test_intent_parity.py` pins the injected-file baseline
  and special-cases the four paths added after the baseline was recorded
  (`3e63cd25`, `330dfd56`) plus normalizes the `syncopated-firstboot` blob;
  `tests/test_intent.py` renders real kickstarts and runs ksvalidator on
  them; `python3 -m pytest tests/` / `just test-py`.

### The injection chain (generation-time)

1. `tasks/blueprint.yml` (§"Inject first-login splash files") defines
   `_osbuild_firstboot_files` (the 7-entry src/path/mode list) plus
   `_osbuild_ansible_pull_enabled` and `_osbuild_ansible_pull_args`
   (normalizes a string `osbuild_ansible_pull_args` by whitespace-splitting).
2. Asserts each source file has no `'''` (TOML literal-string fit); when
   ansible-pull is enabled, asserts the same for the rendered conf.
3. `blockinfile` with marker `# {mark} syncopated-firstboot` appends the
   render of `templates/firstboot-files.toml.j2`: one
   `[[customizations.files]]` per entry (mode + `data` literal block via
   `lookup('ansible.builtin.file', 'firstboot/' ~ f.src, rstrip=false)`),
   plus the conditional `/etc/syncopated-user.conf` and
   `/etc/syncopated-ansible-pull.conf` stanzas.
4. Hardening asserts on sources: the PATH script must not reference
   Linuxbrew / oneAPI / environment-modules / ad-hoc user paths; the splash
   must invoke `syncopated-toolchains` through a `setup_toolchains` call.
5. The kickstart block (`templates/kickstart.toml.j2` →
   `[customizations.installer.kickstart] contents`) renders first:
   lang/keyboard/timezone, `rootpw --lock` (or an enabled root),
   `user --iscrypted` commands, a first `%pre` writing
   `/tmp/syncopated-layout.env` + `/tmp/syncopated-layout.ks`
   (generation-time disk layout), user-force-change `%post` (`chage -d 0`),
   tmpfs `/tmp` postfix — **then includes** the render of
   `templates/kickstart/syncopated.ks.j2` (`osbuild_kickstart_file`).
6. `templates/kickstart/syncopated.ks.j2` itself provides the interactive
   shell of the install: display-mode line (graphical forced when no users
   or no declared disk, else `osbuild_kickstart_mode` text|cmdline — cmdline
   forbidden with `osbuild_disk_encrypt`), **`firstboot --disable`**,
   `reboot` + dhcp network when unattended, the disk-selection `%pre`
   (excludes install-media/removable/USB/RO disks, NVMe preferred, serial +
   capacity guards, countdown on tty8 abortable by any key, surplus MiB to
   /home), `%include /tmp/partitions.ks`, and the `%post` that boots the
   installed system to **`systemctl set-default multi-user.target`** (so
   first login happens on tty1), unmasks/enables cockpit.socket, initializes
   the flatpak system repo, and swaps ffmpeg-free→ffmpeg when online.
   Rendered kickstart must never contain `'''` or `--passphrase`.

### First-boot UX (as AGENTS.md's "How the image hands off" documents)

ISO boots Anaconda (only a LUKS passphrase prompt when
`disk.encrypt: true`) → installs with `firstboot --disable` → boots
`multi-user.target` → user logs in on tty1 with the initial password
(from `<blueprint>.credentials.txt`, forced change via `chage`), the profile
hook runs the splash → splash: update → toolchains → (optional) ansible-pull
→ set `graphical.target` default → print yadm commands → marker → offer
`systemctl isolate graphical.target`.

### ansible-pull wiring

- Role defaults (`roles/osbuild/defaults/main.yml`):
  `osbuild_ansible_pull_repo: ""`, `osbuild_ansible_pull_args: []`.
  The pair is **playbook-level only — an intent cannot arm the pull**.
  `osbuild_ansible_pull_args` may be a list or a whitespace-split string;
  e.g. `["-C", "main", "-i", "localhost,", "local.yml"]`.
- Enabling condition (blueprint.yml + defaults comment): both repo and args
  non-empty **and** `osbuild_firstboot_enabled: true`; then the blueprint
  gets `[[customizations.files]] path="/etc/syncopated-ansible-pull.conf"`
  rendered from `templates/ansible-pull.conf.j2`:
  `ANSIBLE_PULL_REPO=<quoted string>` then
  `ANSIBLE_PULL_ARGS=(<quoted words>)` — a **bash-sourced file**: string
  scalar + array.
- Runtime semantics (`syncopated-firstboot`): the `ansible_pull` step exists
  only when `/etc/syncopated-ansible-pull.conf` is readable
  (`ANSIBLE_PULL_ENABLED=1` adds it to `SYSTEM_STEPS`). `run_ansible_pull`
  re-declares `ANSIBLE_PULL_REPO=''` + `ANSIBLE_PULL_ARGS=()`, sources the
  conf, skips (`RC_SKIPPED`) when repo/args empty or `ansible-pull` binary
  missing (image must carry ansible-core + git), else runs
  `sudo ansible-pull -U "$ANSIBLE_PULL_REPO" "${ANSIBLE_PULL_ARGS[@]}"`
  right after the dnf update step and before the target step. Failures are
  reported and setup continues.
- When Layer 1 (workstation repo) runs its armed first-login pull, that
  repo's `common` role deploys its **own** `syncopated-firstboot` to the same
  path — "single ownership, next writer wins"; the handoff is recorded in
  `workstation/docs/end-to-end-validation.md`.

## Verification

From the `Justfile` (recipes: groups build/pkg/setup/test; `just` lists all):

- `just setup` — `.venv` + `requirements.txt`, `requirements.yml`
  collections, `bundle install`.
- `just doctor` — bats, shellcheck, ansible-lint, rsync, ssh, vagrant,
  ksvalidator checks.
- `just check-host` — ssh, passwordless sudo, image-builder on the builder
  (default `tinybot`; override `just host=gir ...` /
  `OSBUILD_HOST=gir`).
- `just lint` — `_shellcheck` (all shebang'd git-tracked files, `.j2`
  excluded), `validate-intents` (every `profiles/examples/*.yml` against
  `schema/intent.schema.json` via jsonschema), `ansible-lint` (bare — there
  is **no `.ansible-lint` config**), `bundle exec rubocop`.
- `just test` — `test-py` (`.venv/bin/python -m pytest tests/`), `test-bats`
  (`bats -r roles/osbuild/tests/`), `test-role` (each
  `roles/osbuild/tests/validate_*.yml` with
  `-i roles/osbuild/tests/inventory`; kickstart one gets
  `-e ksvalidator=...`), `test-ruby` (`bundle exec rspec`), `test-features`
  (`bundle exec cucumber`).
- `just validate-intents`, `just ci-lint` (lint + `just --fmt --check
  --unstable` + recipe-list check), `just ci-test` (= test). Outside CI:
  `just test-manifest`, `just test-vm <iso>` (`SYNCOPATED_VM_ISO=... pytest
  tests/test_vm_install.py -s`), `just mutant`.
- Isolated firstboot/kickstart commands (AGENTS.md documents; still valid):
  `ansible-playbook roles/osbuild/tests/validate_firstboot_injection.yml`,
  `bats roles/osbuild/tests/kickstart/`,
  `ansible-playbook roles/osbuild/tests/validate_kickstart_injection.yml -e ksvalidator=$(which ksvalidator)`,
  and the aggregate
  `ansible-playbook roles/osbuild/tests/test.yml -e ksvalidator=$(which ksvalidator)`.
- Check-mode/syntax-check entry points: running `ansible-playbook
  <playbook> --check` / `--syntax-check` against `playbooks/build.yml -e @profiles/<name>.yml`
  is the canonical ISO path; `just iso <name> --check` forwards trailing
  args (build recipes never prompt; `osbuild_only_generate` gates build: generate-only by default in the role, `just` recipes pass
  `-e osbuild_only_generate=false`). Generation-only runs write
  blueprints/credentials to `osbuild_output_dir` without building.
- Role README (`roles/osbuild/README.md`) is the full variable/kickstart/
  firstboot reference; README.md's §"How the image hands off" is the
  narrative version.

## Layer Boundaries

Three-repo stack (this is layer 0, per AGENTS.md, verified):

1. **osbuild (this repo)** — base image: composes correctness into the
   machine before it exists (ISO / qcow2 / vagrant / CUDA container builds;
   bootc uses the inverted pattern targeting `/usr/etc` at build time).
2. **workstation** — host: converges the running machine after install via
   ansible-pull. The `workstation` repo at
   `/home/b08x/WorkspaceV3/Syncopated/workstation` vendors **this repo as a
   git submodule at `vendor/osbuild`** (`.gitmodules`:
   `https://gitlab.com/syncopatedX/osbuild.git`), **currently pinned at
   `3653bb3`** (`v0.5.0-52-g3653bb3`) — which is behind this repo's HEAD;
   bumping the submodule is a deliberate pin, not an implied sync.
3. **dotfiles** — user layer via yadm; the splash only downloads yadm and
   *prints* clone/bootstrap commands; it never touches dotfiles itself.

Path ownership rules:

- The image (this repo) writes only `/etc/**` (via kickstart/[[customizations.files]]
  and %post) and `/usr/local/bin/syncopated-*`; user-layer paths
  (`~/.local/bin`, `~/.bun`, `~/.cargo`, `~/.rbenv`, `~/go`, dotfiles) are
  written **only at first login by scripts running as the user**, never
  baked into the image.
- `/etc/profile.d/syncopated-path.sh` deliberately excludes Linuxbrew
  (`/home/linuxbrew/.linuxbrew`), intel oneAPI, environment-modules, and
  `~/Tools/bin`/`~/Workspace/bin` as Layer-2 (yadm) concerns.
- Supporting playbooks reference firstboot only to disable it:
  `playbooks/osbuild.yml` ("VM images are not installed by Anaconda: no
  kickstart, no splash"), `playbooks/osbuild-fedora44-vagrant.yml`, and
  `playbooks/osbuild-rocky-cuda-container.yml` ("image-builder rejects
  installer customizations for the container type") all set
  `osbuild_firstboot_enabled: false`; the CUDA container also sets
  `osbuild_kickstart_enabled: false`, `osbuild_kickstart_sudoers: false`,
  `osbuild_flathub_enabled: false`.

## Known doc/code inconsistencies (for the redesign phases)

- `validate_firstboot_injection.yml` and its header comments still say
  “three files/firstboot/ entries”; `check_injection.py` checks only 3 of
  the now-7 injected paths. `tests/test_intent_parity.py` explicitly absorbs
  the late-added four.
- `defaults/main.yml` describes `osbuild_firstboot_enabled` as appending
  “syncopated-firstboot, its launcher, and the XDG autostart entry” —
  stale: 7 files are injected (the 4-toolchain/PATH additions since
  commits `3e63cd25`/`330dfd56`/`a83e5cd`).
- `firstboot.bats` cites `goals/first-boot-yadm-splash/facts.md`, which no
  longer exists under `goals/`.
- Commit style is not uniformly conventional+emoji (see git log sample in
  Conventions); follow the dominant `emoji type[(scope)]: subject` form.
