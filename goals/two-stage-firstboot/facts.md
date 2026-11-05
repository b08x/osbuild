# Facts — Two-Stage Firstboot Convergence

Source-verified against the three repository skills (Scout-authored, 2026-11:
osbuild, workstation, yadm-dotfiles) and direct tree inspection at the
osbuild HEAD `ad7957e`, workstation HEAD `ea18eb5` (branch `development`),
yadm HEAD (git dir `~/.local/share/yadm/repo.git`) on the authored date of
this goal. Every fact carries a path; "verified directly" means re-checked
in the tree during this Specifier pass.

## osbuild (layer 0, SSOT)

- **F-01** — The firstboot suite is 7 files in
  `roles/osbuild/files/firstboot/`: `syncopated-firstboot` (0755 →
  `/usr/local/bin/syncopated-firstboot`), `syncopated-firstboot-launcher`
  (0755 → `/usr/local/bin/syncopated-firstboot-launcher`),
  `syncopated-firstboot.desktop` (0644 → `/etc/xdg/autostart/`),
  `syncopated-firstboot.sh` (0644 → `/etc/profile.d/`),
  `syncopated-path.sh` (0644 → `/etc/profile.d/`),
  `rbenv.sh` (0644 → `/etc/profile.d/`),
  `syncopated-toolchains` (0755 → `/usr/local/bin/syncopated-toolchains`).
  Source: skill §"The 7 files"; injection wiring in
  `roles/osbuild/tasks/blueprint.yml` (`_osbuild_firstboot_files`).
- **F-02** — Ansible-pull wiring today: `roles/osbuild/defaults/main.yml`
  L382–388 sets `osbuild_ansible_pull_repo: ""` and
  `osbuild_ansible_pull_args: []` (verified directly). Conf conf is injected
  (`/etc/syncopated-ansible-pull.conf` from
  `roles/osbuild/templates/ansible-pull.conf.j2`) only when BOTH are
  non-empty AND `osbuild_firstboot_enabled` — so today **no default profile
  arms the pull**.
- **F-03** — The conf template renders a bash-sourced pair:
  `ANSIBLE_PULL_REPO='...'` + `ANSIBLE_PULL_ARGS=(...)` (verified directly,
  `roles/osbuild/templates/ansible-pull.conf.j2`).
- **F-04** — Runtime pull semantics: `run_ansible_pull()` in
  `syncopated-firstboot` skips (`RC_SKIPPED`) when repo/args empty or the
  `ansible-pull` binary is missing, else runs `sudo ansible-pull -U
  "$ANSIBLE_PULL_REPO" "${ANSIBLE_PULL_ARGS[@]}"` after the dnf update step,
  before the graphical-target step; failures reported, setup continues.
  Source: skill §ansible-pull wiring.
- **F-05** — Splash step-machine: `wait_for_network` → `update` (sudo dnf;
  `UPDATES_INSTALLED` flag) → `toolchains` → optional `ansible_pull` →
  `set_graphical_target` (only when a DM is installed and default isn't
  already graphical) → reboot offer (only when updates installed; reboot
  does NOT write the marker) → tool report → yadm handoff (yadm
  download-if-missing; clone/bootstrap **printed, never run**) →
  `write_marker` → optional `systemctl isolate graphical.target`. Source:
  skill §Splash execution flow; `DOTFILES_URL` default
  `https://github.com/b08x/dots.git` with `SYNCOPATED_YADM_URL` /
  `SYNCOPATED_DOTFILES_URL` seams (verified directly in
  `roles/osbuild/files/firstboot/syncopated-firstboot` L19, L29, L337ff).
- **F-06** — Current marker: `${XDG_STATE_HOME:-$HOME/.local/state}/syncopated/firstboot.done`,
  per-user; launcher and tty1 profile hook exit early when it exists;
  by-name invocation always runs ("Setup was completed before
  (<timestamp>). Running again."). Concurrency: `flock` on
  `$XDG_RUNTIME_DIR/syncopated-firstboot.lock`. Source: skill §Marker /
  state-dir convention.
- **F-07** — profile.d hook trigger conditions (interactive, `/dev/tty1`,
  non-root, non-SSH, marker absent) verified in
  `roles/osbuild/files/firstboot/syncopated-firstboot.sh`; hook sources
  `/etc/profile.d/syncopated-path.sh` first (collation-order dependency).
- **F-08** — Kickstart `%post` in `roles/osbuild/files/kickstart/syncopated.ks`
  sets `systemctl set-default multi-user.target`, unmasks/enables
  cockpit.socket, `firstboot --disable`, `chage -d 0` user force-change,
  rootpw lock; the boot-to-tty1 handoff is already implemented.
  Source: skill §injection chain; prior goal
  `goals/firstboot-multiuser-and-build-progress/` (Phase A COMPLETED).
- **F-09** — Blueprint injection: `blockinfile` marker `# {mark}
  syncopated-firstboot` is load-bearing idempotence; every source asserted
  free of `'''` (TOML literal-string fit), `rstrip=false` byte-exact file
  loads; conditional stanzas for `/etc/syncopated-user.conf`
  (`WORKSTATION_USER={{ osbuild_users[0].name }}`, only when users exist)
  and the pull conf. Source: skill §injection chain; template
  `roles/osbuild/templates/firstboot-files.toml.j2`.
- **F-10** — Test surface: `roles/osbuild/tests/firstboot/firstboot.bats` =
  **51 @test entries** (verified directly, `grep -c '@test'`), symlink-farm
  stubs in `roles/osbuild/tests/firstboot/stubs/` (git/yadm/curl/gum/sudo/
  systemctl/nm-online/dnf/ansible-pull + `_lib.sh`), env-driven stub
  behavior (`STUB_LOG`, `SUDO_RC`, `DNF_RC`, `ANSIBLE_PULL_RC`,
  `GUM_QUEUE`, …).
- **F-11** — Injection-validation gap: `roles/osbuild/tests/firstboot/check_injection.py`
  `INJECTED` set checks only 3 of 7 paths (firstboot, launcher, desktop);
  the other 4 covered only by blueprint asserts and
  `tests/test_intent_parity.py` special-casing; the header comments of
  `tests/validate_firstboot_injection.yml` still say "three files". Source:
  skill §Known doc/code inconsistencies.
- **F-12** — The firstboot bats header cites `goals/first-boot-yadm-splash/facts.md`
  which no longer exists (goal packages move).
- **F-13** — Feature gates: `playbooks/osbuild.yml`,
  `playbooks/osbuild-fedora44-vagrant.yml`,
  `playbooks/osbuild-rocky-cuda-container.yml` all set
  `osbuild_firstboot_enabled: false` (VM/container images), so ADR-4's
  default-arm does not affect them.
- **F-14** — Only `[[customizations.files]]` and kickstart inject files —
  blueprint injection (F-09) is the ONLY baking mechanism; there is no
  %post ansible-pull (by design — an hour of `%post` looks like Anaconda
  hanging).
- **F-15** — osbuild Tier-2 dialect: `osbuild_*` public defaults,
  `_osbuild_*` internal facts; no group_vars/host_vars; profile YAML is
  loaded `-e @profiles/<name>.yml` ⇒ extra vars outrank role defaults
  (ADR-4's override path). Validated against `schema/intent.schema.json`
  (`validate-intents`; intent schema has NO ansible-pull field today —
  verified directly).
- **F-16** — Workstation vendors osbuild as a submodule at
  `vendor/osbuild`, pinned `3653bb3` (v0.5.0-52), behind osbuild HEAD
  `ad7957e` (verified directly: `git submodule status`); re-pin is a
  deliberate act at goal end.
- **F-17** — Commit style: `emoji type[(scope)]: subject` dominant in
  osbuild (e.g. `ad7957e` `✨ feat: …`); workstation follows
  `docs/conventions.md` same shape; yadm mixes plain + emoji (recent
  `021536c` plain, `5c9d0f9` emoji) — glyph use recommended going forward.

## workstation (layer 1)

- **F-18** — `roles/user/tasks/firstboot.yml` exists but is ORPHANED:
  `roles/user/tasks/main.yml` includes only `assert`, distro vars, `uv`,
  `bun`, `go`, `cargo`, `gnome-extensions`, `vscode-extensions` (verified
  directly — no firstboot include). It deploys a 4-file variant (core,
  launcher, `.desktop`, profile hook) to the same 4 paths as osbuild's
  first 4 files.
- **F-19** — `roles/common` firstboot IS wired: dispatcher include at
  `roles/common/tasks/main.yml` L87–90 behind
  `common_firstboot_enabled | default(true) | bool`;
  `common_firstboot_enabled: true` at `roles/common/defaults/main.yml` L51;
  argument_specs entry at `roles/common/meta/argument_specs.yml` L108–110.
  Its 4 files are byte-IDENTICAL to `roles/user`'s 4 files (verified
  directly: `diff -q` identical) — and both are the outdated variant
  (missing `syncopated-path.sh`, `rbenv.sh`, `syncopated-toolchains`, and
  the whole two-stage design).
- **F-20** — Double-writer: both roles copy to
  `/usr/local/bin/syncopated-firstboot`, `-launcher`,
  `/etc/xdg/autostart/syncopated-firstboot.desktop`,
  `/etc/profile.d/syncopated-firstboot.sh`; `common` runs before `user` in
  `playbooks/workstation.yml` and `local.yml`, so once `user` is wired the
  pair becomes a last-writer-wins conflict (failure point 2 / one-file-one-
  owner rule in `docs/conventions.md`).
- **F-21** — Become model: `roles/user/tasks/main.yml` applies
  `become: true, become_user: "{{ user.name }}"` to every include;
  `local.yml`'s user play is `become: true,
  become_user: "{{ _local_user }}"` where
  `_local_user: "{{ workstation_user | default(user.name | default('b08x')) }}"`
  (L392–399, verified directly). The role has no handlers; registrations
  use `_user_*`.
- **F-22** — Tier 1 / Tier 2 dialect (skill §Variable Scoping): Tier 1
  unprefixed inventory vars (`user.*`, `enable_desktop`,
  `workstation_prompt_reboot`, …); Tier 2 `user_*` role defaults with the
  `user_firstboot | default(bool) | bool` feature-flag dialect; Tier 2 may
  lazily consume Tier 1 (`gpu_install_intel_oneapi: "{{ intel_oneapi_install
  | default(false) | bool }}"` precedent); registered vars `_`-prefixed;
  role defaults are NOT visible to including playbooks (the reason the
  marker writer lives in the role).
- **F-23** — Dispatcher/assert discipline: `assert.yml` under
  `<role>_assert_enabled | default(true) | bool`, tags
  `[<role>, "assert", "always"]`; feature includes tagged
  `[feature, role]`; virtual verification = ansible-lint +
  `--tags assert --check` + `--syntax-check`; stdout callback
  `rich_ci_formatter` emits no PLAY RECAP (verify by exit code).
- **F-24** — Play order (`playbooks/workstation.yml`): repos → common →
  system roles → user → tools → post-flight; `local.yml` = Play 1 system
  (become root) + Play 2 user (become_user user). Roles never reboot; only
  workstation.yml post-flight may (gated `workstation_prompt_reboot`).
- **F-25** — Within-repo precedent for a parity/test check: roles ship
  `tests/inventory` (+ some `test.yml`); a localhost check-mode playbook
  followed the same pattern elsewhere (roles/tuning, tools, containerd,
  libvirt, nas).
- **F-26** — `roles/user/meta/argument_specs.yml` exists (all 2026-11
  entries) — new `user_firstboot_*` entries slot in beside
  `user_install_uv` etc.
- **F-27** — osbuild-baked `/etc/syncopated-user.conf`
  (`WORKSTATION_USER={{ osbuild_users[0].name }}`, F-09) is read by NOTHING
  in `local.yml` today (verified directly: no `syncopated-user` /
  `WORKSTATION_USER` reference) — the pre-flight read is a designed gap-fix
  (ADR-level, local.yml pre_tasks).

## yadm dotfiles (layer 2)

- **F-28** — `bootstrap` is the orchestrator (`set -uo pipefail`): upstream
  preflight `check_drift_and_collisions` registered as step `preflight`
  (`bootstrap` L169–220, L472 — verified directly: `yadm status
  --porcelain` modified files, `yadm ls-files` `##` alternates,
  Backup-Diff-Proceed / Overwrite / Abort with `mktemp -d /tmp/yadm_backup_*`
  + `yadm diff | gum pager` review), then `shell`, `decrypt`, `alternates`,
  then every executable in `bootstrap.d/` in name order.
- **F-29** — Step-registry UX: `register_step NAME CMD`, redrawn step list
  with ok/skipped/failed; non-interactive → failed step recorded, others
  still run, bootstrap exits 1 at end; interactive → `choose "NAME failed"
  retry skip abort`; `RC_OK=0 RC_FAILED=1 RC_SKIPPED=2` defined in
  `scripts/syncopated-theme.sh`. Run-by-name: `yadm bootstrap --only ansible-pull`
  remains available; skipping must be informative, never silent.
- **F-30** — `bootstrap.d/02-ansible-pull.sh`: header carries
  `# bootstrap: needs-sudo`; hardware probes (`SYNCOPATED_GPU_DETECTED`,
  `SYNCOPATED_KVM_DETECTED`), desktop resolution
  (`SYNCOPATED_DESKTOP_UI_ENVIRONMENT` > interactive menu > detection),
  default tags `repos,common,tuning,networking[,gpu],containerd[,libvirt],`
  `[desktop_ui,desktop,]tools,user`; precedence
  `SYNCOPATED_ANSIBLE_TAGS` > menu > defaults; runs
  `run_ansible_tags "ansible-pull" "$tags_csv" 1 "$extra_vars"` (verified
  directly). **No marker logic exists anywhere in the yadm tree** (skill:
  "no marker, lock, or first-run state file exists").
- **F-31** — `scripts/ansible-runner.sh` (verified directly L34–40, L172, L204–205,
  L233): pull URL default `https://gitlab.com/syncopatedX/workstation.git`;
  `PLAYBOOK=local.yml`; `BRANCH=${SYNCOPATED_ANSIBLE_PULL_BRANCH:-development}`;
  `--checkout` flag; checkout cached at
  `$XDG_CACHE_HOME/syncopated/ansible-pull`; `NEEDS_SUDO=1` →
  `--ask-become-pass`; logs `ansible-<step>.log` + `-session.log` under
  `$XDG_CACHE_HOME/syncopated/`.
- **F-32** — Test harness: `tests/helpers.bash` `make_env` builds an
  isolated `$T` (own `$HOME`, `$T/bin` symlinks, copies real `scripts/` +
  per-test step), exports `SYNCOPATED_NO_ANIM=1`, `$USER=tester`,
  `XDG_CACHE_HOME=$T/home/.cache`; `stub NAME BODY` writes fake binaries;
  `tests/ansible.bats` setup() stubs `gum`, `ansible-pull`, `sudo` (sudo
  stub already pattern-matches args — marker-path stubbing fits) and
  unsets the `SYNCOPATED_ANSIBLE_*` family (verified directly L1–30).
- **F-33** — yadm marker guidance (skill §Where Marker/State Files Should
  Live): root-owned `/root/.initial-firstboot` — "the workstation playbook
  (running as root) is the natural writer; the step would check it with
  `sudo test -f`, and the step itself never writes it"; top-of-`main()`
  check before desktop/tag computation; env seams
  `SYNCOPATED_ANSIBLE_PULL_FIRSTBOOT_MARKER` + `_FORCE` in the setup()
  unset list; per-user state convention is `$XDG_CACHE_HOME/syncopated/`.

## Cross-repo / precedence

- **F-34** — No `%post` ansible-pull exists in any kickstart — approved
  architecture: Anaconda gap on ISO install; pull happens post-reboot at
  stage 1 of firstboot (F-04) or at bootstrap on vanilla.
- **F-35** — osbuild layer rules: image writes only `/etc/**` and
  `/usr/local/bin/syncopated-*`; user-layer paths (mostly `~/*`) — dotfiles —
  are written only as the logged-in user by scripts the image ships
  (never baked). The workstation layer owns system-path convergence for
  already-installed machines; both write the SAME 7 files at the same
  system paths by accepted design ("single ownership, next writer wins",
  recorded in `docs/end-to-end-validation.md`).
- **F-36** — workstation `docs/bootstrap.md` documents a parallel legacy
  relay (`scripts/bootstrap.sh` → `syncopated-bootstrap-root.sh` →
  `scripts/syncopated-firstboot` / `scripts/01-ansible-pull.sh`) as the
  "stock Fedora Server rebuild" path; `scripts/syncopated-firstboot` in the
  workstation repo is a stage-3 variant distinct from both the role file
  copies and the osbuild SSOT (verified directly: separate self-contained header and marker handling). This
  goal updates docs but does not retire the relay (see Open Questions #4).
- **F-37** — Commit conventions: per-repo commit style noted in F-17;
  each repo commits independently; only the workstation repo's submodule
  re-pin (`vendor/osbuild` → the osbuild goal commit) couples them.
