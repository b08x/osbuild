# Goal — Two-Stage Firstboot Convergence

Make the three-layer Syncopated stack reach **PARITY**: an ISO-built machine
(layer 0 bake + stage-1/stage-2 firstboot) and a vanilla install converged by
hand-run `yadm bootstrap` end in the **identical state**, converging through
the same ansible-pull (workstation repo) and the same bootstrap orchestrator
(yadm dotfiles).

- Verified facts: [facts.md](facts.md)
- Execution plan: [plan.md](plan.md) (incl. the Phase-6 architect record:
  audit verdict, QA residual matrix, impact assessment, commit decomposition)
- Status: **Implementation (Phases 2–5) COMPLETE and QA-complete at
  working-tree level; architect audit APPROVED (zero new pattern
  violations)** — per-repo commits NOT yet made. Outstanding proof
  obligations (live-ISO burn matrix, gir-virt QA items 2–4 re-runs,
  vendor re-pin, osbuild docs alignment) are scheduled in plan.md
  §Phase 6. HEADs at audit time: osbuild `ad7957e` (working tree carries
  the goal changes, uncommitted); workstation `ea18eb5` branch
  `development` (goal changes uncommitted, incl. pre-staged deletions);
  yadm `021536c` (goal changes uncommitted);
  `vendor/osbuild` index pin `3653bb3` with an UNCOMMITTED intermediate
  gitlink `ad7957e` (do not commit; re-pin once, to the osbuild goal
  commit — plan Step 11 / proof obligation #5).

## Objective

Split the current single-shot `syncopated-firstboot` splash into a two-stage
convergence flow, wire ansible-pull into every default ISO profile, and make
the yadm `02-ansible-pull.sh` step conditional on a machine-level
pull-success marker — so that both the ISO path and the vanilla path converge
the machine exactly once, through the same tooling, and never nag again while
remaining runnable by name.

### Approved flow (ISO path)

1. Anaconda installs (`firstboot --disable`, `%post` sets
   `multi-user.target` — already implemented) → reboot → console.
2. User logs in on tty1 → `/etc/profile.d/syncopated-firstboot.sh` fires
   **STAGE 1**: wait network → `dnf upgrade` → toolchains → **ansible-pull**
   (reading `/etc/syncopated-ansible-pull.conf`) → pull succeeds →
   workstation playbook writes the pull-success marker → set
   `graphical.target` default → prompt reboot.
3. Reboot → graphical greeter (COSMIC focus) → XDG autostart launcher fires
   **STAGE 2**: offers to AUTO-RUN `yadm clone --bootstrap` (not print-only),
   with drift/collision preflight, bootstrap-style step-registry UX, retry /
   skip / abort, and a per-user stage-2 marker so the offer never nags again
   but stays runnable by name.
4. `yadm bootstrap`'s `02-ansible-pull.sh` becomes CONDITIONAL on the marker:
   ISO-installed machines skip it (`RC_SKIPPED`); vanilla installs run the
   pull exactly as stage 1 would have, and the pull writes the same marker.

### Approved flow (vanilla path — parity)

User installs yadm → clones dotfiles → `yadm bootstrap` →
`02-ansible-pull.sh` sees no marker → privileged pull against `local.yml` →
workstation roles converge the machine **and deploy the same firstboot
suite** (synced from the osbuild SSOT) → marker written → remaining
bootstrap steps continue. Subsequent logins: profile.d / autostart hooks see
the markers and stay silent → parity with an ISO machine.

## Scope

| Repo | Layer | Affected surfaces |
|---|---|---|
| osbuild | 0 (SSOT) | `files/firstboot/*` (7-file suite), `defaults/main.yml`, `tasks/blueprint.yml`, `templates/` (unchanged mechanism), `tests/firstboot/firstboot.bats`, `tests/firstboot/check_injection.py`, `tests/validate_firstboot_injection.yml`, README / AGENTS docs |
| workstation | 1 (convergence) | `roles/user` (files/firstboot sync, tasks/firstboot.yml, tasks/main.yml, defaults, argument_specs), `roles/common` (firstboot retirement), `local.yml` (user pre-flight), docs |
| yadm dotfiles | 2 (bootstrap) | `bootstrap.d/02-ansible-pull.sh`, `tests/ansible.bats`, `AGENTS.md` |

---

## Architecture Decision Records

### ADR-1 — Stage split mechanism: one script, explicit stage argument (option a)

**Decision.** Keep a single `syncopated-firstboot` script; add an explicit
stage argument (`--stage 1|2`, plus `-1`/`-2` shorthands) and a conservative
**mode-detection default** when run with no argument:

- no graphical session (`$DISPLAY`/`$WAYLAND_DISPLAY` unset) and machine
  marker absent → stage 1;
- graphical session and per-user stage-2 marker absent → stage 2 offer;
- otherwise → summary splash (status of both stages + the commands).

The two trigger surfaces pass the stage **explicitly** — no detection on the
hot path:

- `/etc/profile.d/syncopated-firstboot.sh` → `syncopated-firstboot --stage 1`
  (gated: interactive, `/dev/tty1`, non-root, non-SSH, machine marker absent);
- `/etc/xdg/autostart/syncopated-firstboot.desktop` → launcher →
  `syncopated-firstboot --stage 2` (gated on the per-user stage-2 marker).

**Why not (b) two scripts + stage markers.** Both options need stage markers
anyway (machine-level pull marker + per-user stage-2 marker — see ADR-3);
(b)'s only real difference is a second binary. A second binary would
duplicate the step registry, splash/theme harness, `flock` single-instance
guard, `ensure_user_path`, marker discipline, and the by-name contract, and
would grow the injected-file count from 7 to 8 — changing the blueprint
injection chain, the workstation sync surface, the bats stub farm, and the
pytest parity baseline for zero functional gain. One file keeps the UX-parity
requirement satisfiable by construction (there is literally one step
registry).

**Risks & mitigations.** Script size grows (~20 KB today → est. 26–30 KB):
the blueprint.toml `'''` literal-fit assert (`tasks/blueprint.yml`) guards
this; stage 2 stays thin because it delegates the heavy lifting (ADR-2).

**Stage 1 steps (order):** `wait_for_network` → `update` (`sudo dnf -y
upgrade --refresh`) → `toolchains` (`syncopated-toolchains`) →
`ansible_pull` (enabled only when `/etc/syncopated-ansible-pull.conf` is
readable; `sudo ansible-pull -U "$ANSIBLE_PULL_REPO" "${ARGS[@]}"`) →
`verify_pull_marker` (assert machine marker exists after a reported pull
success; warn-and-continue otherwise) → `set_graphical_target` → reboot
prompt (reboot offered when updates installed; stage-1 completion does NOT
depend on the reboot happening — the machine marker gates re-runs).

**Stage 2 steps (order):** splash → offer `Run yadm setup now` / `Show commands` / `Skip for this machine` → on run: install_yadm
(download-if-missing), then `yadm clone --bootstrap $DOTFILES_URL` → report
per-step exit codes from the bootstrap orchestrator (ADR-2) → write per-user
stage-2 marker. On `Show commands`: print exactly the commands stage 2 would
run (current behavior preserved, see ADR-7). On `Skip`: write the stage-2
marker with a `declined` note and exit `RC_SKIPPED`(2) — the offer never nags
again; **running `syncopated-firstboot --stage 2` (or the bare name) by hand
always shows the offer/commands** (per-user marker gates only the autostart
hook, never by-name execution — same discipline as the current
`firstboot.done` handling).

**Markers (summary — details in ADR-3):**

| Marker | Owner/Writer | Purpose | Gates |
|---|---|---|---|
| `~/.initial-firstboot` (primary workstation user's home; `root:root 0644` — ADR-3 phase-4 amendment) | root — written by the workstation ansible pull (ADR-3) | machine reached layer-1 convergence via a full pull | stage-1 tty1 hook; `02-ansible-pull.sh` |
| `${XDG_STATE_HOME:-~/.local/state}/syncopated/firstboot-stage2.done` | the user (stage-2 script) | this user completed/declined the yadm bootstrap offer | XDG autostart stage-2 launcher |
| legacy `${XDG_STATE_HOME:-~/.local/state}/syncopated/firstboot.done` | (existing machines) | read compat-only: stage-2 gate also honors it | prevents the offer from nagging on machines already onboarded by the previous splash |

**Env seams (bats)**: existing `SYNCOPATED_*` set plus
`SYNCOPATED_STAGE2_MARKER` (override stage-2 marker path) and
`SYNCOPATED_FIRSTBOOT_MACHINE_MARKER` (override machine-marker path for
hook/script tests). All new seams follow the
`SYNCOPATED_SOMETHING=value` convention and default to the production paths.

### ADR-2 — Stage 2 executes yadm's own flow; it does not reimplement bootstrap steps

**Decision.** Stage 2's auto-run is a thin wrapper: install yadm if missing,
then run **`yadm clone --bootstrap $DOTFILES_URL`** — one command. Upstream
yadm runs the orchestrated path: clone, then `$YADM_DIR/bootstrap`, which
begins with the authoritative `check_drift_and_collisions()` preflight
(modified-file detection via `yadm status --porcelain`, alternate targets via
`yadm ls-files`/`##`, Backup-Diff-Proceed / Overwrite / Abort flow —
verified in `bootstrap` L169–220), then the step registry
(ok/skipped/failed, retry/skip/abort when interactive, exit contract
0/1/2). Step-by-step reimplementation (ruby/zsh/flatpaks/rubymine/obsidian)
stays in the yadm repo; stage 2 prints/relays the orchestrator's step list.

**Justification.** The requirement is "mirror, not reimplement". Delegation
makes drift handling and UX parity *guaranteed*: the same code that a
vanilla user runs is what the ISO user runs — that is the parity definition
itself. Reimplementing `check_drift_and_collisions` inside the firstboot
script would fork the logic across layers and violate the osbuild layer
boundary ("the splash … never touches dotfiles itself" becomes "the splash
hands dotfiles work to the tool that owns it").

**Stage-2 registry (displayed steps):** `yadm` (install-or-skip),
`clone+bootstrap` (delegated; exit code relayed), `report` (marker write +
completion notice). Failure of the delegated run surfaces the orchestrator's
own recorded step states; the three-choice offer (retry / show commands /
abort) mirrors bootstrap's `choose "NAME failed" retry skip abort`.

**`DOTFILES_URL`** stays `https://github.com/b08x/dots.git` unless the
`SYNCOPATED_DOTFILES_URL` seam overrides it (unchanged).

### ADR-3 — Pull-success marker: `~/.initial-firstboot` (the primary workstation user's home), written by the pull (workstation user role), checked — never written — by stage 1 and bootstrap

> **AMENDMENT (approved at the Phase-4 human review).** The marker moved OUT
> of `/root`. Rationale: stock installs ship `/root` as `0550 root:root`, so
> a non-root console user can never stat `/root/.initial-firstboot` — the
> tty1 hook would have re-fired stage 1 at every console login on real
> converged ISO machines (an AC-2 violation invisible to the stubbed bats
> suite, which env-overrides the marker path). The home location makes the
> original gate decision 2 (0644 + plain non-sudo checks) trivially true and
> removes the sudo requirement from every non-pull check. The resolution of
> the `/root` 0550 risk is: the path is `~/.initial-firstboot` — the primary
> workstation user's home — resolved via `$HOME` in the shell surfaces and
> `user.home` in Ansible, overridable through the same seams.

**Decision (as amended).**

- **Path**: `~/.initial-firstboot` — the primary workstation user's home
  (`${HOME:-/home/$(id -un)}/.initial-firstboot` in the shell surfaces,
  `{{ user.home | default('/home/' ~ user.name) }}/.initial-firstboot` in
  the workstation role; the original `/root` shape was rejected at the
  Phase-4 review for the 0550-unstat-able reason above).
- **Mode/content**: `root:root`, mode `0644`, content = one ISO-8601
  timestamp (world-readable deliberately: the non-root profile.d hook,
  stage-1 script and `02-ansible-pull.sh` need `test -f` without
  interleaving `sudo` into login shells; the content is not secret).
- **Writer — exactly one**: a final task in `roles/user/tasks/firstboot.yml`
  (workstation repo), executed in root context (ADR-6), **gated to
  full-convergence pull runs** via `ansible_run_tags` (runs == all, or the
  selection covers the machine tags AND the `user` tag). Because *both*
  entry paths execute the same pull of `local.yml` — stage 1 via
  `sudo ansible-pull`, vanilla via `run_ansible_tags` — the writer is
  identical in both paths. There is no firstboot-script writer and no
  yadm-step writer; they only `test -f` it.
- **Readers**: stage-1 verify step (script), tty1 profile hook (silent gate),
  `02-ansible-pull.sh` (top of `main()`, plain `test -f` — no sudo for the
  check, env-overridable path, `SYNCOPATED_ANSIBLE_PULL_FORCE=1` bypass).

**Why the playbook, not the firstboot script or the yadm step.** The yadm
skill explicitly recommends: "the workstation playbook (running as root) is
the natural writer; the step would check it with `sudo test -f`, and the
step itself never writes it." A firstboot-script writer would be silent on
the vanilla path (firstboot never ran there), forcing a second writer and
breaking the ONE-writer rule. A yadm-step writer would be silent on the ISO
path's stage-1 pull (bootstrap not yet cloned at that point). Only the pull
is common to both paths.

**Partial-tag runs do not write the marker — by design.** A
`--tags user`-only pull has not converged the machine; writing the marker
would make `02-ansible-pull.sh` skip forever on the strength of a partial
run. The gate tests the run's tag selection before writing. Consequence: a
user who picks partial tags in the bootstrap menu simply re-runs a
full-tag pull once; documented and accepted.

**Idempotency**: the marker task is `stat`-guarded (skip if present) —
second pull run reports zero changes at the marker task.

**Tier-2 ownership**: the path is SSOT'd as `user_firstboot_marker_path` in
`roles/user/defaults/main.yml` (role defaults are not visible to playbooks —
another reason the writer lives in the role, not in `local.yml`).

### ADR-4 — Arming the pull: role defaults, not per-intent schema fields

**Decision.** In the osbuild repo, change the role defaults (Tier 2,
`osbuild_`-prefixed, `roles/osbuild/defaults/main.yml`):

```yaml
osbuild_ansible_pull_repo: "https://gitlab.com/syncopatedX/workstation.git"
osbuild_ansible_pull_args: ["-C", "development", "-i", "localhost,", "local.yml"]
```

Both were `""`/`[]` before (verified) — which is precisely why no default
profile currently arms the pull. The enabling condition (both non-empty AND
`osbuild_firstboot_enabled: true`) is unchanged: with non-empty defaults,
**every firstboot-enabled ISO profile bakes
`/etc/syncopated-ansible-pull.conf`** from `templates/ansible-pull.conf.j2`,
and stage 1's `ansible_pull` step activates. VM/vagrant/container playbooks
are unaffected: they set `osbuild_firstboot_enabled: false`, which gates the
conf injection too.

The values are canonically aligned with the yadm runner's defaults
(`scripts/ansible-runner.sh`: URL `https://gitlab.com/syncopatedX/workstation.git`,
`BRANCH=development`, `PLAYBOOK=local.yml`) — one pull contract across
layers.

**Override / opt-out path (already exists, no schema churn):** profiles are
loaded via `-e @profiles/<name>.yml` — extra vars outrank role defaults, so a
profile may override either key per-image; setting
`osbuild_ansible_pull_repo: ""` in a profile disables the conf (stage-1 pull
step then reports `RC_SKIPPED`), preserving today's behavior as an explicit
negative.

**Alternatives rejected.**
- *Playbook-level var in `playbooks/build.yml`*: adds a second default layer
  on top of role defaults; still requires defaults-editing semantics; every
  consumer of `roles/osbuild` without the playbook loses the default.
- *Intent-schema field (`intent.ansible_pull`)*: schema + validation +
  pytest parity + examples churn for a need already served by the `-e`
  override path. The current design already declares the pair
  "playbook-level only"; moving the *default* into role defaults is the
  single change that makes "default profiles actually pull" true with zero
  per-profile configuration.

**Guard to add** (`tasks/blueprint.yml`, when the pull is enabled): assert
the rendered conf contains no `'''` (existing pattern) and warn-level
documentation that the profile's component set must carry `ansible-core`
and `git` (the stage-1 step skips with `RC_SKIPPED` when `ansible-pull` is
missing — the existing self-guard — but a hard assert on the conf-render
path keeps single source of truth honest).

### ADR-5 — Workstation consolidation: full removal of `common` firstboot; `user` role becomes the sole workstation-repo owner of the suite

**Decision.** The workstation repo gets ONE firstboot owner: `roles/user`.

1. **Retire `roles/common` firstboot COMPLETELY** (not gate-off):
   delete `roles/common/tasks/firstboot.yml` and
   `roles/common/files/firstboot/`, remove the dispatcher include
   (`roles/common/tasks/main.yml` L87–90), the
   `common_firstboot_enabled` default (`defaults/main.yml` L51), and the
   `argument_specs.yml` entry (L108–110).
2. **Sync the full 7-file suite** from the osbuild SSOT
   (`vendor/osbuild` submodule → `roles/user/files/firstboot/`):
   `syncopated-firstboot` (0755), `syncopated-firstboot-launcher` (0755 →
   `/usr/local/bin`), `syncopated-firstboot.desktop` (0644 →
   `/etc/xdg/autostart`), `syncopated-firstboot.sh` (0644 →
   `/etc/profile.d`), **plus the three files the user role does not ship
   today**: `syncopated-toolchains` (0755 → `/usr/local/bin`),
   `syncopated-path.sh` (0644 → `/etc/profile.d`),
   `rbenv.sh` (0644 → `/etc/profile.d`).
3. **Wire the orphaned** `roles/user/tasks/firstboot.yml` into the
   dispatcher (`tasks/main.yml`) behind
   `user_firstboot_enabled | default(true) | bool`, tags
   `["firstboot", "user"]` — replacing its current 4-file body with the
   data-driven 7-file deployment (see Variable Schema) + the marker task
   (ADR-3).

**Why full removal vs `common_firstboot_enabled: false`.** The
one-file-one-owner rule (docs/conventions.md / failure point 2): both roles
today copy *the same four files* to the same four paths
(`/usr/local/bin/syncopated-firstboot` et al.); `common` runs before `user`
in every playbook, so once `user` is wired the roles would double-write and
"last writer wins" at the byte level — an actively harmful tie. Flipping the
default to `false` would keep dead files, a dead flag, and a dead argspec
entry in the tree while the stale-variant files remain a copy-paste hazard.
Removal converts the tiebreak into an invariant. Breaking-change note:
`--tags firstboot` no longer matches any `common` tasks — firstboot is now
`user`-scoped (`--tags firstboot,user`); `--tags common` no longer deploys
firstboot. Documented in `docs/usage.md` and the role READMEs.

**Why the `user` role, not `common`.** The suite is the *user-space
onboarding surface* (it runs as the logged-in user; stage 2 is entirely
user-layer); its content is synced from osbuild SSOT with the yadm handoff
as its purpose — a Layer-1↔Layer-2 seam, matching the user role's charter.
`common` is system baseline/hardening with no legitimate firstboot stake.

### ADR-6 — Become/become_user split for the user-role firstboot tasks

**Decision.** The user role's dispatcher currently applies
`become: true, become_user: "{{ user.name }}"` to every include (the role
runs *as* the workstation user). `firstboot.yml` deploys to root-owned
system paths (`/usr/local/bin`, `/etc/xdg/autostart`, `/etc/profile.d`) and
writes `~/.initial-firstboot` (see ADR-3 phase-4 amendment) — so its dispatcher entry applies
`become: true, become_user: root` instead. Within the pull the play is
already privileged (`sudo ansible-pull` / `--ask-become-pass`), so user→root
escalation is available. `assert.yml`'s effective-UID assertion already runs
in the user context and is untouched; firstboot.yml carries its own
directory/executable sanity guards per existing patterns (block/rescue with
human-readable diagnostics).

### ADR-7 — By-name behavior is preserved everywhere

**Decision (constraint, restated as an invariant):** invoking
`/usr/local/bin/syncopated-firstboot` interactively by name ALWAYS shows the
splash and the current step/commands panel (today's contract: "Setup was
completed before (<timestamp>). Running again."). Markers gate only the
automatic triggers (profile hook, XDG autostart) and the yadm step's
conditional — never by-name execution. Stage 1 run-by-name on a converged
machine re-runs its steps idempotently and reports; stage 2 run-by-name
always shows the yadm offer/commands.
Likewise `yadm bootstrap --only ansible-pull` remains runnable by name;
its skip message is informative, not silent (see AC-9).

---

## Variable Schema

### osbuild (layer 0 — Tier 2 role defaults, `osbuild_` prefix)

| Variable | Default (new) | Notes |
|---|---|---|
| `osbuild_ansible_pull_repo` | `"https://gitlab.com/syncopatedX/workstation.git"` (was `""`) | ADR-4; override per profile via `-e`; `""` disables conf |
| `osbuild_ansible_pull_args` | `["-C", "development", "-i", "localhost,", "local.yml"]` (was `[]`) | ADR-4; list or whitespace-split string (unchanged normalization) |
| `osbuild_firstboot_enabled` | `true` (unchanged) | still gates the whole 7-file implant + conf |
| `_osbuild_firstboot_files` / `_osbuild_ansible_pull_*` | internal facts (unchanged names) | dispatcher/blueprint wiring, `_osbuild_` prefix preserved |

No Tier 1 class exists in osbuild (no group_vars/host_vars — verified);
no intent-schema change.

### workstation (layer 1)

**Tier 2 — `roles/user/defaults/main.yml` (`user_` prefix):**

| Variable | Default | Meaning |
|---|---|---|
| `user_firstboot_enabled` | `"{{ enable_firstboot \| default(true) \| bool }}"` | gate for the include in `tasks/main.yml`; lazily consumes Tier 1 (gpuInstall-pattern) |
| `user_firstboot_files` | 7-entry list `{src, dest, owner: root, mode}` matching the osbuild injection table | data-driven deployment loop; keeps role content aligned with SSOT by construction |
| `user_firstboot_marker_path` | `"{{ user.home \| default('/home/' ~ user.name) }}/.initial-firstboot"` | pull-success machine marker (ADR-3 phase-4 amendment); writer task + stat-guard |
| `user_firstboot_marker_write` | `true` | escape hatch (e.g. dev hosts wanting repeated pulls) |

New `roles/user/meta/argument_specs.yml` entries mirror the above
(choices/type documentation only — no behavior).

**Tier 1 — optional inventory knob (`inventory/group_vars/**/*.yml`,
unprefixed):**

| Variable | Example | Meaning |
|---|---|---|
| `enable_firstboot` | `false` on `headless`/`dev` where desired | host-scope opt-out consumed by the Tier 2 gate; default `true` when absent |

**Playbook-level facts (`local.yml`, `_`-prefixed private facts per repo
rule):** existing `_local_user`/`workstation_user` resolution gains one
pre-flight step: read `/etc/syncopated-user.conf` (`WORKSTATION_USER=` line)
**when present** and use it to set `workstation_user` before the current
`user.name`/`b08x` fallback chain. The conf is baked by osbuild exactly for
this purpose; today nothing in `local.yml` reads it (verified — gap noted
in facts.md F-29) and a fresh ISO pull would fall back to the hardcoded
`b08x`.

**Handlers / firewall:** none. The firstboot surface manages no services
and opens no ports (cockpit.socket is already enabled by kickstart `%post`).
Restart/reload handlers: none required. Explicitly out of firewall scope.

### yadm dotfiles (layer 2 — Bash env contract, not Ansible vars)

| Seam | Default | Purpose |
|---|---|---|
| `SYNCOPATED_ANSIBLE_PULL_FIRSTBOOT_MARKER` | `~/.initial-firstboot` (the primary workstation user's home) | marker path override (tests; `make_env`) |
| `SYNCOPATED_ANSIBLE_PULL_FORCE` | unset (bypass when `1\|yes\|true`) | run the pull despite the marker (re-converge by name) |

Both go into the `tests/ansible.bats` `setup()` unset list alongside the
existing `SYNCOPATED_*` unsets. `02-ansible-pull.sh` keeps its
`# bootstrap: needs-sudo` header (the pull run needs sudo; the marker check
itself is a PLAIN `test -f` against the world-readable home-based marker —
no sudo) and the 0/1/2 exit contract.

---

## Task Structure Plans

### osbuild — no new task files; modified surfaces

- `files/firstboot/syncopated-firstboot`: stage argument, stage-1 refactor,
  stage-2 flow (ADR-1/2), both marker disciplines, by-name semantics.
- `files/firstboot/syncopated-firstboot.sh` (profile hook): exec
  `syncopated-firstboot --stage 1`, gate added: skip silently when the
  machine marker exists (readable 0644, no sudo in the hot path).
- `files/firstboot/syncopated-firstboot-launcher` + `.desktop`: pass
  `--stage 2`; gate on per-user `firstboot-stage2.done` (and legacy
  `firstboot.done`); no sudo in the launcher (unchanged invariant).
- `defaults/main.yml` (ADR-4) + doc-comment updates.
- `tasks/blueprint.yml`: conf-render asserts; stage-2 hardening assert that
  `syncopated-firstboot` references the stage-2 marker constant (same
  style as the existing `setup_toolchains` invoke assert).
- `tests/firstboot/firstboot.bats`: extend (51 → est. 75+) for stage
  separation, marker gating, stage-2 yadm auto-run with stubbed `yadm`
  (stub records calls; `YADM_QUEUE`/`YADM_CLONE_RC` seams in stub-farm
  style), drift-mirror delegation (assert stage 2 calls `yadm clone
  --bootstrap` and relays its exit code — NOT that it reimplements
  `check_drift_and_collisions`), exit contract 0/1/2.
- `tests/firstboot/check_injection.py`: close the 3-of-7 gap — assert all
  7 injected paths (cheap, table-driven off a shared constant).
- `tests/validate_firstboot_injection.yml`: header comments updated
  ("three files" → "seven files"); `tests/test_intent_parity.py` can then
  drop its four-path special-casing (cleaner phase).

### workstation — role-level task files

- `roles/user/tasks/firstboot.yml` (rewritten): ensure-dirs (3) →
  `loop: user_firstboot_files` copy tasks → marker task (ADR-3) →
  block/rescue diagnostics. Tags `["firstboot", "user"]` throughout.
- `roles/user/tasks/main.yml`: one dispatcher include (ADR-5), root apply
  (ADR-6).
- `roles/user/tasks/assert.yml`: unchanged platform/user assertions (the
  role still asserts as user; firstboot's own root-context guards live in
  firstboot.yml).
- `local.yml`: `WORKSTATION_USER`-conf pre-flight read (F-29 fix).
- `roles/common`: deletions only (ADR-5).
- Parity gate: `roles/user/tests/check_firstboot_parity.yml` (a
  localhost check-mode playbook) diffing `roles/user/files/firstboot/`
  against the pinned submodule `vendor/osbuild/roles/osbuild/files/firstboot/`
  file-by-file (with `firstboot-stage2` delta expectations zero) — run
  in the repo's verification docs alongside `--tags assert --check`.

### yadm

- `bootstrap.d/02-ansible-pull.sh`: marker check at top of `main()`
  (before desktop/tag computation). Skip message names the marker path;
  `RC_SKIPPED` return.
- `tests/ansible.bats`: marker-present (skip), marker-absent (run),
  force-run, env-override-path cases (stub `sudo`, `make_env`).
- `AGENTS.md`: conditional-pull contract documented.

---

## Gherkin Acceptance Criteria

**AC-1 — ISO stage 1 runs the armed pull**
```gherkin
Given an ISO built from a default intent profile with osbuild_firstboot_enabled true
  And the image contains /etc/syncopated-ansible-pull.conf with
      ANSIBLE_PULL_REPO=https://gitlab.com/syncopatedX/workstation.git and -C development
  And the system has booted to multi-user.target with no ~/.initial-firstboot
When the created user logs in interactively on /dev/tty1 with SSH unset and EUID nonzero
Then /etc/profile.d/syncopated-firstboot.sh execs "syncopated-firstboot --stage 1"
  And stage 1 runs wait_for_network, then dnf upgrade, then syncopated-toolchains
  And stage 1 runs "sudo ansible-pull -U https://gitlab.com/syncopatedX/workstation.git -C development -i localhost, local.yml"
  And the wall-clock banner shows the step registry with ok/skipped/failed states
  And on pull success the run's tag selection covered system and user so
      the marker task creates ~/.initial-firstboot in the primary user's home (root:root 0644, an ISO-8601 timestamp)
  And stage 1 sets the default target to graphical.target
  And the script offers a reboot
```

**AC-2 — Stage 1 does not nag after convergence**
```gherkin
Given ~/.initial-firstboot exists on an ISO-installed machine
When the user logs in again on any console or graphical session
Then the profile.d hook stays silent and the XDG autostart entry does not run stage 1
  And "syncopated-firstboot" invoked by name still shows the splash and step report
```

**AC-3 — Reboot into graphical, stage 2 offers yadm auto-run**
```gherkin
Given the machine rebooted into graphical.target and the user logged into COSMIC
  And ~/.local/state/syncopated/firstboot-stage2.done does not exist
  And legacy ~/.local/state/syncopated/firstboot.done does not exist
When the XDG autostart entry fires the launcher
Then the launcher runs "syncopated-firstboot --stage 2"
  And the user sees "Run yadm setup now / Show commands / Skip for this machine"
  And choosing "Show commands" prints "yadm clone --bootstrap <DOTFILES_URL>" verbatim
  And choosing "Skip" writes the stage-2 marker and exits 2 without nagging on later logins
  And choosing "Skip" still leaves "syncopated-firstboot --stage 2" runnable by name
```

**AC-4 — Stage 2 auto-runs the delegated flow with drift preflight**
```gherkin
Given the user chooses "Run yadm setup now" in stage 2
  And ~/.local/bin/yadm is missing
Then stage 2 downloads yadm to ~/.local/bin (or prints the manual curl on failure)
  And stage 2 runs exactly "yadm clone --bootstrap https://github.com/b08x/dots.git"
  And the yadm bootstrap preflight reports modified files and alternates
      with Backup-Diff-Proceed / Overwrite / Abort handling identical to a vanilla run
  And bootstrap steps proceed in their usual registry with ok/skipped/failed states
  And on a failed bootstrap interactive runs offer retry/skip/abort
  And on completion the per-user firstboot-stage2.done marker exists
  And stage 2 exit code respects the 0/1/2 contract (2 when the user declined/skipped)
```

**AC-5 — Vanilla path runs the pull and writes the same marker**
```gherkin
Given a vanilla Fedora install with no ~/.initial-firstboot
  And yadm cloned dotfiles and bootstrap started
When bootstrap.d/02-ansible-pull.sh runs
Then the top-of-main marker check finds no marker and proceeds
  And the privileged pull runs against local.yml with tag selection from the menu/defaults
  And the workstation user role deploys the 7-file firstboot suite to
      /usr/local/bin and /etc/profile.d and /etc/xdg/autostart identical to the ISO paths
  And a full-tag pull writes ~/.initial-firstboot exactly as on the ISO path
```

**AC-6 — Conditional skip (the parity hinge)**
```gherkin
Given ~/.initial-firstboot exists
When bootstrap.d/02-ansible-pull.sh main() runs
Then the marker check (plain test -f, no sudo, honoring
      SYNCOPATED_ANSIBLE_PULL_FIRSTBOOT_MARKER) precedes desktop/tag computation
  And the step logs "firstboot ansible-pull already completed; skipping" naming the marker path
  And the step returns RC_SKIPPED (2) so the registry draws a skipped step
  And bootstrap continues its remaining user-layer steps unchanged
  And SYNCOPATED_ANSIBLE_PULL_FORCE=1 makes the step run the pull anyway
```

**AC-7 — Marker discipline and idempotence**
```gherkin
Given a machine already marked with ~/.initial-firstboot
When the pull runs again (full tags)
Then the marker task stats the file and reports zero changes at that task
  And ansible-pull's second convergence reports unchanged (ok) for all firstboot copy tasks
  And ansible-lint passes on the workstation repo with zero violations
  And ansible-playbook local.yml --tags assert --check passes pre-flight assertions
  And a partial run (--tags user only) does not rewrite or refresh the marker timestamp
```

**AC-8 — Sync parity between SSOT and the workstation user role**
```gherkin
Given roles/user/files/firstboot synced from vendor/osbuild pinned at the osbuild goal commit
When the parity check runs (roles/user/tests/check_firstboot_parity.yml)
Then each of the 7 files compares byte-identical between
      roles/user/files/firstboot/ and vendor/osbuild/roles/osbuild/files/firstboot/
  And the parity check fails with a named-file diff if any file drifts
  And roles/common contains no file, task, default, or argument_specs entry
      mentioning firstboot (grep returns nothing)
  And grep confirms no playbook or role in the workstation repo writes
      /usr/local/bin/syncopated-firstboot except roles/user
```

**AC-9 — Re-run-by-name across all layers**
```gherkin
Given a fully converged ISO machine with both markers present
When the user runs "syncopated-firstboot" interactively
Then the splash prints the completion notice with the original timestamps and runs anyway
  And "yadm bootstrap --only ansible-pull" prints the skip info and exits 2
  And "syncopated-firstboot --stage 2" shows the yadm offer and commands regardless of markers
```

**AC-10 — Default-profile images arm the pull; other builds unaffected**
```gherkin
Given profile b08x-cosmic-path-fix-f44 rendered via playbooks/build.yml -e @profiles/...
When the blueprint TOML is inspected
Then blockinfile marker "# {mark} syncopated-firstboot" appears exactly once (idempotent re-render)
  And exactly one [[customizations.files]] entry exists per each of the 7 firstboot paths plus /etc/syncopated-ansible-pull.conf
  And no source file or rendered conf contains the ''' sequence
When playbooks/osbuild.yml (vagrant/CUDA) renders
Then firstboot_enabled false suppresses all 7 entries plus the pull conf
```

**AC-11 — Bats: two-stage coverage in osbuild**
```gherkin
When bats roles/osbuild/tests/firstboot/firstboot.bats runs
Then stubbed-yadm tests assert stage 2 invokes "yadm clone --bootstrap" with the exit code relayed
  And stage-separation tests assert the tty1 hook passes --stage 1 and the launcher passes --stage 2
  And marker tests assert the hooks silence themselves when their marker exists
  And all 51 pre-existing tests still pass plus the new stage cases (est. 75+ total)
  And check_injection.py asserts all 7 injected paths (3-of-7 gap closed)
```

**AC-12 — Exit contract and seams stay green in yadm**
```gherkin
When shellscheck runs over bootstrap, scripts/, and bootstrap.d/
Then shellcheck reports no new findings in 02-ansible-pull.sh
When bats tests/ runs in the yadm tree
Then the marker-present, marker-absent, force, and env-override-path cases pass
  And the setup() unset list covers SYNCOPATED_ANSIBLE_PULL_FIRSTBOOT_MARKER and _FORCE
  And no test writes outside the make_env sandbox and sudo is stubbed in every case
```

---

## Pattern Compliance Notes (the 15 patterns)

- **P5 Pre-flight Check Block**: local.yml's `WORKSTATION_USER`-conf read;
  role `assert.yml` gates untouched; stage-1 `wait_for_network` is the
  script-side pre-flight (unchanged).
- **P6 Role Composition**: firstboot ownership moves to the user role with a
  single dispatcher entry — no new roles.
- **P7 Tag-as-Select**: `firstboot` feature tag + `user` role tag on the new
  include; `assert`/`always` discipline preserved.
- **P8 Backup-on-Write**: not applicable (all paths are new-or-owned
  root-owned copies); no in-place file edits introduced.
- **P9 Block-as-Unit**: firstboot.yml deploy loop wrapped in block/rescue
  with human-readable diagnostics (matches gpu/intel pattern).
- **P10 Environment Injection**: `WORKSTATION_USER` conf → `workstation_user`
  fact; `osbuild_users[0].name` SSOT preserved at the bake layer.
- **P11 Conditional Feature Flags**: `user_firstboot_enabled` Tier-2 gate,
  `enable_firstboot` Tier-1 lazy consumption — exact feature-flag dialect.
- **P12 Post-task Lifecycle**: reboot stays a *prompt* in firstboot (roles
  never reboot — `systemctl reboot` only via the user's interactive choice,
  as today); no ansible reboot tasks added.
- **P13 Debug-as-Progress**: dispatcher start include messages unchanged;
  stage banners built from /etc/os-release (script-side).
- **Single-ownership / one-file-one-owner**: ADR-5's core argument — the
  four-path double-writer tie between `common` and `user` is eliminated.
- **Idempotence**: stat-guarded marker; copy-based deploys; blockinfile
  marker in osbuild unchanged; two-run renders byte-stable.
- **Layer boundaries**: osbuild bakes only `/etc/**` and
  `/usr/local/bin/syncopated-*`; workstation deploys the same system paths
  only from `roles/user`; yadm keeps all `$HOME/**` writes; markers live
  exactly where each layer's skill prescribes (root machine marker; XDG
  state per-user marker).
- **Distro switching**: unchanged everywhere (firstboot suite is distro-
  agnostic by design; user/common distro vars untouched).
- **Firewall**: no ports opened by any layer of this goal.
- **Verification layers**: per repo — osbuild `just lint`/`just test` +
  validate playbooks; workstation ansible-lint + `--tags assert --check` +
  `--syntax-check` + parity check; yadm `bats tests/` + shellcheck.

---

## Open Questions for Human Review — RESOLVED (human gate, recorded here)

The eight open questions below were answered at the human gate before
implementation. Items 1–4 are binding decisions; 5–8 adopt their proposed
defaults.

1. **Stage-2 migration for existing machines** — CONFIRMED silent-honor:
   existing `~/.local/state/syncopated/firstboot.done` is treated as
   STAGE-2 COMPLETE. No consent run, no nag; read-compat only (the legacy
   marker is never written again, only honored by the stage-2 gates).
2. **Partial-tag pulls never write the marker** — CONFIRMED (ADR-3 default).
3. **Marker mode and location** — CONFIRMED 0644 `root:root` with one
   ISO-8601 timestamp; **AMENDED at the Phase-4 review**: the path moved from
   `/root/.initial-firstboot` to `~/.initial-firstboot` (the primary
   workstation user's home). Non-root checks use plain `test -f` with no
   sudo anywhere — under `/root` (0550 root:root on stock installs) the
   marker was unstat-able by the console user and the tty1 hook would have
   re-fired stage 1 at every login (AC-2 violation).
4. **Workstation `scripts/` legacy relay** — DECIDED TO RETIRE IN THIS GOAL
   (supersedes the plan's docs-only note): `scripts/bootstrap.sh`,
   `scripts/syncopated-bootstrap-root.sh`, `scripts/syncopated-firstboot`
   (stage-3 variant) and `scripts/01-ansible-pull.sh` are removed with the
   goal. Docs referencing them are updated by this goal's cleaner phase.
5. **Pull-inventory arg `-i localhost,`** — accepted cosmetic difference; the
   yadm runner keeps its `"<hostname>,"` default (no change to the runner).
6. **`--accept-host-key`** — not needed; **https** (not ssh) confirmed as the
   canonical pull URL (`https://gitlab.com/syncopatedX/workstation.git`).
7. **Marker gate definition** — CONFIRMED: full-convergence = "ansible_run_tags
   == all, or the tag selection covers both the machine (system) tags AND the
   user tag". Partial-tag runs write no marker.
8. **Branch default `development`** — confirmed for both layers
   (`osbuild_ansible_pull_args` and the yadm runner); if a `main` default is
   adopted later, both must flip together.

**Implementation-phase notes (recorded by the implementer):**
- The `vendor/osbuild` submodule in the workstation repo is already checked
  out at `ad7957e` (== the pre-goal osbuild HEAD). The osbuild working tree
  now carries the goal changes ahead of the pin, so the workstation sync was
  taken from the singleton working tree; the submodule re-pin (plan Step 11)
  happens after the osbuild commits land, and the workstation parity playbook
  is green only from that point.

## Original open questions (as authored)

1. **Stage-2 migration for existing machines** (already-onboarded hosts have
   legacy `firstboot.done`): design treats legacy marker as stage-2-done
   (no nag). Alternative: require one explicit stage-2 consent run on every
   existing machine. Silent-honor chosen; confirm.
2. **Partial-tag pulls never write the marker** (ADR-3): a user who
   deliberately chooses a narrow tag set in the bootstrap menu will be
   offered the pull again on next bootstrap. Acceptable?
3. **`/root/.initial-firstboot` mode 0644** (not 0600): chosen so the
   profile hook needs no `sudo` on each console login. A `0600` variant
   forces `sudo -n test -f` in the hook; we prefer 0644 (timestamp content
   only). Confirm.
4. **Workstation `scripts/` legacy relay** (`bootstrap.sh`,
   `syncopated-bootstrap-root.sh`, `syncopated-firstboot`,
   `01-ansible-pull.sh` — documented as the "stock Fedora Server rebuild"
   path in docs/bootstrap.md): plan updates the docs only; the relay is
   left functional. Retire in a follow-up goal, or fold its removal into
   this one?
5. **Pull-inventory arg** `-i localhost,` (osbuild conf) vs the yadm runner's
   `"<hostname>,"` default: both produce single-host local inventories;
   keeping them as-is means the two paths' pull args are cosmetically
   different. Align `localhost,` in both, or accept the cosmetic
   difference? (Design default: accept, no change to the runner.)
6. **Default args include `--accept-host-key`?** The first USB-boot pull on
   a fresh install will prompt interactively for the GitLab host key when
   the repo URL is SSH-based; the chosen https URL avoids the issue. Asked
   only to confirm https (not ssh) as the canonical pull URL.
7. **Marker gate key wording**: full-convergence is defined as
   "ansible_run_tags == all, or tag selection covers both the system and
   user plays." Confirm this is the intended boundary (vs. e.g. "always
   write on any successful pull").
8. **osbuild `osbuild_ansible_pull_args` default branch `development`**
   matches the yadm runner default; if the workstation repo will grow a
   `main`-as-default convention, both must flip together.
