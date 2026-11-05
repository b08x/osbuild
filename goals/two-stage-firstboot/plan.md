# Implementation Plan — Two-Stage Firstboot Convergence

Work order for the pipeline phases. Each step names its repo, files, and
target phase(s). Phase vocabulary: **implementer** (build the change),
**cleaner** (retire/update docs & dead code), **hardener** (guards, asserts,
tests, idempotence), **qa** (cross-repo verification matrix), **architect**
(cross-repo coupling: submodule re-pin, contract sign-off). One
conventional commit per repo per step group (`emoji type(scope): subject`,
per each repo's convention — facts F-17).

Ordering constraint: **osbuild steps 1–2 land first** (they define the SSOT
suite); workstation sync (steps 4–7) and yadm work (steps 8–9) proceed
against that commit; the submodule re-pin (step 11) closes the wedge.
Steps 8–9 can proceed in parallel with 4–5 — the marker path contract
(`/root/.initial-firstboot`, env seams) is fixed in goal.md ADR-3 and does
not depend on the osbuild code.

---

## Step 1 — osbuild: two-stage firstboot suite [implementer]

**Repo**: osbuild. **Files**:
- `roles/osbuild/files/firstboot/syncopated-firstboot` — stage argument
  (`--stage 1|2` + detection default), stage-1 refactor (add
  `verify_pull_marker`, re-order per ADR-1), stage-2 flow (three-choice
  offer, `install_yadm`, delegate `yadm clone --bootstrap`, marker write,
  by-name discipline), new seams `SYNCOPATED_STAGE2_MARKER` /
  `SYNCOPATED_FIRSTBOOT_MACHINE_MARKER`, legacy `firstboot.done` compat
  read.
- `roles/osbuild/files/firstboot/syncopated-firstboot.sh` — exec with
  `--stage 1`; silent gate on machine marker.
- `roles/osbuild/files/firstboot/syncopated-firstboot-launcher` — exec with
  `--stage 2`; gate on per-user stage-2 marker (+legacy); launcher contains
  no sudo (invariant).
- `roles/osbuild/files/firstboot/syncopated-firstboot.desktop` — Exec syntax
  confirmation only (no change expected).
- `roles/osbuild/defaults/main.yml` — ADR-4 defaults
  (`osbuild_ansible_pull_repo` / `_args`) + comment refresh (the
  `osbuild_firstboot_enabled` comment is stale — 7 files, not 3).
- `roles/osbuild/tasks/blueprint.yml` — stage-2 hardening assert (script
  references the stage-2 marker & `yadm clone --bootstrap`, same style as
  the `setup_toolchains` assert); pull-conf asserts (`'''`-free conf, existing pattern);
  ansible-core/git presence note).

**Verification**:
`bats roles/osbuild/tests/firstboot/firstboot.bats` (extended suite green),
`just lint` (shellcheck on the edited scripts), blueprint render of
`profiles/b08x-cosmic-path-fix-f44.yml --check` (conf stanza present,
7+1 file entries, one blockinfile marker).

**Commit**: `✨ feat(firstboot): two-stage convergence with armed ansible-pull`

## Step 2 — osbuild: bats + injection-validation hardening [hardener]

**Repo**: osbuild. **Files**:
- `roles/osbuild/tests/firstboot/firstboot.bats` — new `yadm`/`git`-stub
  cases: stage separation (hook `--stage 1`, launcher `--stage 2`),
  machine-marker gating of hook & stage-1, stage-2 marker gating of
  autostart, stage-2 auto-run asserting the exact
  `yadm clone --bootstrap <DOTFILES_URL>` invocation and exit relays
  (ok/failed), skip/decline marker write, show-commands print, by-name
  rerun on converged machine, exit contract 0/1/2; update the header's
  stale `goals/first-boot-yadm-splash/facts.md` reference (F-12) to
  `goals/two-stage-firstboot/facts.md`.
- `roles/osbuild/tests/firstboot/stubs/` — add `yadm` stub (call-record +
  `YADM_CLONE_RC` env-driven), maybe extend `_lib.sh` helpers.
- `roles/osbuild/tests/firstboot/check_injection.py` — `INJECTED` set 3→7
  (table from a shared constant; AC-8/11).
- `roles/osbuild/tests/validate_firstboot_injection.yml` — header/docs
  "three files"→"seven files".

**Verification**: `just test-bats`; `ansible-playbook -i
roles/osbuild/tests/inventory roles/osbuild/tests/validate_firstboot_injection.yml`;
`just test` overall.

**Commit**: `✅ test(firstboot): two-stage coverage; close 3-of-7 injection gap`

## Step 3 — osbuild: documentation alignment [cleaner]

**Repo**: osbuild. **Files**: `AGENTS.md`, `README.md` (§"How the image
hands off"), `roles/osbuild/README.md` (§First-Login Splash: two stages,
marker table, marker semantics, pull default-arming), the stale
`osbuild_firstboot_enabled` description (F-11/F-15 doc bugs absorbed).

**Verification**: `just ci-lint`; doc-focused cucumber/rspec suites unaffected.

**Commit**: `📝 docs(firstboot): document two-stage flow and default pull arming`

## Step 4 — workstation: sync + wire the user-role firstboot suite [implementer]

**Repo**: workstation. **Files**:
- `roles/user/files/firstboot/` — copy the 7 SSOT files from the osbuild
  goal commit (overwrite the 4 stale files, add `syncopated-toolchains`,
  `syncopated-path.sh`, `rbenv.sh`).
- `roles/user/tasks/firstboot.yml` — rewrite: ensure-dirs
  (`/usr/local/bin`, `/etc/xdg/autostart`, `/etc/profile.d`), data-driven
  copy loop over `user_firstboot_files`, marker task (`stat`-guarded
  `user_firstboot_marker_path`, gated on `ansible_run_tags` full run,
  root-context), block/rescue diagnostics, tags `["firstboot","user"]`.
- `roles/user/tasks/main.yml` — dispatcher include behind
  `user_firstboot_enabled | default(true) | bool`, `apply: become: true,
  become_user: root` (ADR-6), tags `["firstboot","user"]`.
- `roles/user/defaults/main.yml` — `user_firstboot_enabled` (lazy Tier-1
  `enable_firstboot`), `user_firstboot_files` list, `user_firstboot_marker_path`,
  `user_firstboot_marker_write`.
- `roles/user/meta/argument_specs.yml` — matching entries.
- `roles/user/README.md` — firstboot section.
- `local.yml` — pre-flight: read `/etc/syncopated-user.conf` when present →
  `workstation_user` (F-27 fix), before the existing `_local_user` chain.

**Verification**: `ansible-lint`; `ansible-playbook local.yml --syntax-check`;
`ansible-playbook local.yml --tags assert --check`; two consecutive
check-mode runs unchanged on a dev host (gir).

**Commit**: `✨ feat(user): own the 7-file two-stage firstboot suite + pull marker`

## Step 5 — workstation: retire common-role firstboot [cleaner]

**Repo**: workstation. **Files** (deletions/removals only):
- delete `roles/common/tasks/firstboot.yml`;
- delete `roles/common/files/firstboot/`;
- `roles/common/tasks/main.yml` — remove the dispatcher include (L87–90);
- `roles/common/defaults/main.yml` — remove `common_firstboot_enabled` (L51);
- `roles/common/meta/argument_specs.yml` — remove the entry (L108–110);
- `roles/common/README.md` — drop firstboot mentions.

**Verification**: grep — no `firstboot` references remain in
`roles/common` (AC-8); `ansible-lint`; full `--extra-vars`-free
`--check` of `playbooks/workstation.yml` for the common role.

**Commit**: `🔥 chore(common): remove firstboot deployment (user role owns it)`

## Step 6 — workstation: parity gate + hardening [hardener]

**Repo**: workstation. **Files**:
- `roles/user/tests/check_firstboot_parity.yml` — localhost check-mode
  playbook: byte-compare each of the 7 files in
  `roles/user/files/firstboot/` against
  `vendor/osbuild/roles/osbuild/files/firstboot/` (fails naming drifted
  files); wire into the repo verification docs (AGENTS.md / docs/usage.md).

**Verification**: run the parity check against the current pin (green only
after Step 11's re-pin or by checking out the osbuild goal commit in the
submodule); `--tags assert --check`; idempotence double-run.

**Commit**: `✅ test(user): firstboot SSOT parity gate`

## Step 7 — workstation: docs + legacy-relay clarification [cleaner]

**Repo**: workstation. **Files**:
- `docs/usage.md` (firstboot owner + `--tags firstboot,user`), 
- `docs/bootstrap.md`, `docs/overview.md`, `docs/end-to-end-validation.md`
  (rewrite the embedded claims: common-role gate table row L226 now points
  at `roles/user`; `ws/scripts/...` references annotated per Open Q-4;
  stage-3 wording updated),
- `AGENTS.md`.

**Verification**: doc grep consistency (`syncopated-firstboot` references
point at the user role); `just`-equivalent verification commands still
copy-paste accurate.

**Commit**: `📝 docs: firstboot ownership moves to user role; two-stage parity map`

## Step 8 — yadm: conditional 02-ansible-pull [implementer]

**Repo**: yadm dotfiles (`~/.config/yadm`, git dir
`~/.local/share/yadm/repo.git`). **Files**:
- `bootstrap.d/02-ansible-pull.sh` — top-of-`main()` marker check
  (before desktop/tag computation):
  `sudo test -f "${SYNCOPATED_ANSIBLE_PULL_FIRSTBOOT_MARKER:-/root/.initial-firstboot}"`,
  bypass `${SYNCOPATED_ANSIBLE_PULL_FORCE}`; present → `info` (message
  names the path) + `return RC_SKIPPED`; header keeps
  `# bootstrap: needs-sudo` (the check itself uses sudo — already declared);
  no `$HOME` writes (the step never writes the marker — F-33).
- `AGENTS.md` — conditional-pull contract + seams.

**Verification**: `shellcheck bootstrap.d/02-ansible-pull.sh`; `bats tests/`.

**Commit**: `✨ feat(ansible-pull): skip convergence when firstboot marker exists`

## Step 9 — yadm: bats cases [hardener]

**Repo**: yadm dotfiles. **Files**:
- `tests/ansible.bats` — `setup()` unset list adds the two new seams; new
  cases: (a) marker-present (`SUDO` stub answers `test -f` path assertion →
  expect skip output + exit 2, no `ansible-pull` call recorded), (b)
  marker-absent (pull runs — existing behavior preserved), (c)
  `SYNCOPATED_ANSIBLE_PULL_FORCE=1` runs despite marker, (d) custom
  `SYNCOPATED_ANSIBLE_PULL_FIRSTBOOT_MARKER` path honored.
- `tests/helpers.bash` only if a shared marker-touch helper proves
  cleaner (optional).

**Verification**: `bats tests/ansible.bats`; full `bats tests/`;
never runs against real `$HOME` (make_env sandbox).

**Commit**: `✅ test(ansible-pull): marker present/absent/force coverage`

## Step 10 — cross-repo QA matrix [qa]

**Repos**: all three (no new commits unless a defect surfaces). Execute
goal.md ACs 1–12 in order; entry points:
- osbuild: `just lint`, `just test` (51+new bats, validate playbooks,
  pytest parity — the 4-path special-casing may be simplified post-F-11),
  `just iso <default-profile> --check` renders with pull conf stanza.
- workstation: ansible-lint zero, `--syntax-check`, `--tags assert
  --check` on `local.yml` and `playbooks/workstation.yml`; parity gate
  green against the re-pinned submodule (Step 11) — order note: run this
  step after Step 11, or pin early on a throwaway branch.
- yadm: `bats tests/` green, shellcheck clean, manual
  `yadm bootstrap --only ansible-pull` skip message on a marked machine
  (gir — expect the ISO-built machine to already carry
  `/root/.initial-firstboot` only after its next full pull; on the dev
  host exercise the `_FORCE` seam instead).
- Exit-code discipline verified through the run (rich_ci_formatter emits
  no PLAY RECAP — check exit codes, F-23).

**Deliverable**: AC matrix with per-AC pass/fail recorded in this goal
directory (`qa-report.md` if the pipeline expects one).

**Status [Phase-6, architect-recorded].** Executed; headline **13/16 green**.
Verified green across all three repos: parity 7/7 byte-identical
(`roles/user/tests/check_firstboot_parity.yml` against the osbuild
singleton — the vendored copy compared informationally, expected red until
the re-pin); single-writer greps clean (no `firstboot` reference remains in
`roles/common`; `roles/user` is the only suite/marker writer); bats
**80/80** (osbuild firstboot) + **192/192** (yadm) + **26/26** (kickstart);
lint **0/0 everywhere**. **3 gir-virt host-scoped items (QA 2–4)
environment-blocked**: SSH known_hosts for 192.168.41.55 is now FIXED by the
Lead; the **passworded-sudo residual stays under user decision** — the
ready-to-paste re-run list is recorded in Phase 6 §gir-virt below.
**Live-ISO burn matrix NOT run** (no default-profile ISO was burned and
installed in this QA pass; the manual AC-1/AC-2/AC-3/AC-10 path remains an
outstanding proof obligation — see the residual matrix). The **9 pre-broken
`tests/test_intent_parity.py` failures were confirmed baseline-identical via
stash** during QA (inherited pre-existing red, not new).

## Step 11 — coupling: submodule re-pin + final commits [architect]

**Repo**: workstation. **Files**: `vendor/osbuild` (gitlink),
`.gitmodules` unchanged.
- `git submodule update --remote vendor/osbuild` → pin to the osbuild
  goal commit (post Steps 1–3); confirm parity gate green (Step 6) at the
  new pin.
- Final conventional commits per repo if anything remains (docs polish).
- Record the three per-repo HEADs + the pin hash in this goal's
  `facts.meta.json`-style metadata or the goal.md status section (matches
  the convention in `goals/firstboot-multiuser-and-build-progress/goal.md`
  §Status & Handoff Summary).

**Commit**: `🔧 chore(vendor): re-pin osbuild submodule for two-stage firstboot`

**Status [Phase-6, architect-recorded].** BLOCKED as designed on the osbuild
goal commits: the re-pin target does not exist yet (the osbuild changes are
uncommitted at HEAD `ad7957e`). The workstation working tree currently
carries an **uncommitted intermediate gitlink change** (`vendor/osbuild`
3653bb3 → `ad7957e`, the pre-goal pin) — do NOT commit it; land the re-pin
exactly once, to the osbuild goal commit. Until then the parity gate stays
green against the osbuild singleton working tree and reports the vendored
copy informationally (expected red by design).

---

## Phase 6 — Architect audit [RECORDED 2026-11]

**Verdict: APPROVED — zero new pattern violations** across the full three-repo
diff (15 patterns re-checked per touched role/file; full report delivered in
the pipeline chat). Durable findings, the residual matrix, the impact
assessment and the commit decomposition are recorded below.

### Findings (all documentation-level; no code defects)

1. `roles/user/README.md:89` (workstation) — claims the marker must live
   "in a root-owned directory outside the workstation home"; contradicts the
   ADR-3 phase-4 amendment, `roles/user/tasks/assert.yml` (marker must be
   INSIDE `user.home`; only the FILE is root:root 0644) and
   `user_firstboot_marker_path`. Stale pre-amendment sentence — fix with the
   workstation docs commit.
2. `roles/user/README.md:5` and `:54` (workstation) — "the only exceptions
   are three bounded root DNF sites" / "exactly three root-escalation sites"
   now undercount: the firstboot include is a fourth, non-DNF root escalation
   site (include-level `apply: become root`, ADR-6), acknowledged at README
   L83 but not reconciled with the two provenance sentences. Fix with the
   docs commit.
3. Index-state advisory (workstation): the deletion groups are currently
   PRE-STAGED in the index (`git diff --cached`: `roles/common/files/firstboot/*`,
   `roles/common/tasks/firstboot.yml`, `scripts/{01-ansible-pull.sh,bootstrap.sh,
   syncopated-bootstrap-root.sh,syncopated-firstboot}`). Nothing is committed;
   `git reset` before composing the commit groups below so each atomic commit
   is a clean pathspec add.
4. osbuild plan Step 3 (documentation alignment) is OUTSTANDING — see proof
   obligation #6.
5. Out-of-plan surface (yadm): `README.md` carries a one-word cosmetic
   working-tree change (linking "yadm" → yadm.io, unrelated to this goal).
   Either fold it ride-along into the yadm commits or set it aside — it is
   NOT part of the goal's designed yadm surface (02-ansible-pull.sh,
   tests/ansible.bats, AGENTS.md).

### Outstanding proof obligations (QA residual matrix)

| # | Item | Status | Blocking |
|---|---|---|---|
| 1 | Live-ISO burn matrix — manual AC-1/AC-2/AC-3/AC-10 on a burned default-profile ISO (stage-1 tty1 flow, armed pull + marker discipline, reboot → stage-2 offer) | **NOT RUN** | no ISO burn performed in this pipeline pass |
| 2 | QA item 2 (gir-virt host-scoped) | environment-blocked → re-run scheduled | SSH known_hosts FIXED by the Lead; re-run follows the gir-virt list |
| 3 | QA item 3 (gir-virt host-scoped) | environment-blocked → re-run scheduled | passworded sudo on gir-virt — **USER DECISION pending** |
| 4 | QA item 4 (gir-virt host-scoped) | environment-blocked → re-run scheduled | passworded sudo on gir-virt — **USER DECISION pending** |
| 5 | Submodule re-pin (plan Step 11) | scheduled | blocked on the osbuild goal commits; intermediate gitlink `ad7957e` exists UNCOMMITTED in the workstation working tree — do not commit it |
| 6 | osbuild docs alignment (plan Step 3): `README.md` §"How the image hands off" (incl. the stale "workstation's `common` role deploys" claim at README.md:252), `roles/osbuild/README.md` §First-Login Splash (single-stage prose, marker table at ~L759+), `AGENTS.md:154` | **NOT EXECUTED** | deferred cleaner phase; must be written before the osbuild docs commit |

Inherited (not blocking): the 9 pre-broken `tests/test_intent_parity.py`
failures, confirmed baseline-identical via stash during QA.

### gir-virt re-run list (QA items 2–4, once privilege is sorted)

Preconditions: gir-virt reachable (known_hosts fixed), and passwordless sudo
OR `--ask-become-pass` for the privilege-touching check runs.

```bash
cd /home/b08x/WorkspaceV3/Syncopated/workstation

# QA-2: reachability + entry-playbook coherence on gir-virt
ansible gir-virt -i inventory/hosts.yml -m ping
ansible-playbook -i inventory/hosts.yml playbooks/workstation.yml --limit gir-virt --syntax-check

# QA-3: fail-fast assertions (incl. the new firstboot manifest/conf/marker asserts)
ansible-playbook -i inventory/hosts.yml playbooks/workstation.yml --limit gir-virt --tags assert --check

# QA-4: check-mode convergence evidence over the new firstboot surface
ansible-playbook -i inventory/hosts.yml playbooks/workstation.yml --limit gir-virt --check
ansible-playbook -i inventory/hosts.yml playbooks/workstation.yml --limit gir-virt --tags firstboot,user --check

# controller-side, re-run alongside for the record
ansible-lint
ansible-playbook roles/user/tests/check_firstboot_parity.yml -i roles/user/tests/inventory
```

(Re-run the QA matrix rows 2–4 verbatim once privilege lands; the list above
implements those rows against the repo's canonical entry points, exit-code
verified — `rich_ci_formatter` prints no PLAY RECAP.)

### Impact assessment

- **Surfaces**: `/usr/local/bin/syncopated-firstboot{,-launcher}`,
  `/usr/local/bin/syncopated-toolchains`,
  `/etc/profile.d/{syncopated-firstboot.sh,syncopated-path.sh,rbenv.sh}`,
  `/etc/xdg/autostart/syncopated-firstboot.desktop` on every machine running
  `local.yml` or `playbooks/workstation.yml` (user role, default-enabled:
  `enable_firstboot` is set nowhere in `inventory/` — the suite is ON for all
  hosts); machine pull marker `~/.initial-firstboot` (primary workstation
  user's home, root:root 0644) — written only by full-tag pulls;
  `/etc/syncopated-user.conf` now consumed by `local.yml` both plays; the
  yadm `bootstrap.d/02-ansible-pull.sh` step is conditional on the same
  marker. No ports, no services, no handlers.
- **Hosts**: all current inventory machines — gir, tinybot, gir-virt (dev),
  ninjabot, soundbot (headless) — plus every future ISO install (default
  profiles now bake the armed pull conf).
- **Groups**: dev, workstations, headless, builder (gir, tinybot).
- **Playbooks**: `local.yml` (pre-flight conf read + user role),
  `playbooks/workstation.yml` (user role). Standalone opt-ins (`nas.yml`,
  `tts.yml`, `transcribe-cpp.yml`, `playbooks/agent-harness/*`) do not
  include `roles/user` — **unaffected** (verified).
- **Blast radius: WIDE** (three repos, three layers, every pull target) —
  but lazy: no host changes until its next pull; each surface is a root-owned
  copy deploy, convergent by construction.
- **Existing deployed machines (gir, tinybot, soundbot, ninjabot)**: carry
  the old 4-file suite + per-user `firstboot.done` until their next full
  pull. On that pull, `roles/user` overwrites the 4 old files and adds the
  3 new ones (byte-identical to the SSOT) and writes the machine marker for
  the first time **in the same run** (bootstrap default tags cover the
  machine tags + `user`, satisfying the full-tag gate) — so there is no
  window where the new tty1 hook is deployed but the marker is absent.
  Legacy per-user `firstboot.done` markers are read **compat-only as
  stage-2-done** (confirmed human decision #1; never rewritten). A machine
  that never pulls again simply keeps the old suite — no stale-gate mismatch
  is possible because old and new suites are gated by different markers and
  the new gates only arrive with the new files.
- **Opt-out**: `enable_firstboot: false` per host/group (Tier 1, unprefixed)
  still deploys nothing; the marker writer can be silenced with
  `user_firstboot_marker_write: false` (dev hosts) and re-stamped with
  `user_firstboot_marker_force: true` — partial-tag runs never write it.

### Commit decomposition (PROPOSAL ONLY — nothing staged, nothing committed)

Proposed atomic groups per repo, following each repo's conventions
(`emoji type(scope): subject`; workstation infers scope; yadm uses its own
style — glyph form recommended per its history). Every commit body ends with
the Mistral Vibe footer:

```
Generated by Mistral Vibe.
Co-Authored-By: Mistral Vibe <vibe@mistral.ai>
```

osbuild (branch `development`):

1. `✨ feat(firstboot): two-stage convergence with armed default ansible-pull`  
   — `roles/osbuild/files/firstboot/syncopated-firstboot{,-launcher,.sh}`,
   `roles/osbuild/defaults/main.yml`, `roles/osbuild/tasks/blueprint.yml`.
2. `✅ test(firstboot): two-stage coverage; close 3-of-7 injection gap`  
   — `tests/firstboot/firstboot.bats`, `tests/firstboot/stubs/yadm`,
   `tests/firstboot/check_injection.py`,
   `tests/validate_firstboot_injection.yml`, `tests/test_intent_parity.py`.
3. `📝 docs(firstboot): document two-stage flow and default pull arming` —
   **OUTSTANDING** (proof obligation #6; write
   README.md/roles/osbuild/README.md/AGENTS.md first).
4. `📝 docs(goals): record two-stage-firstboot audit, QA residuals, commit decomposition`  
   — `goals/two-stage-firstboot/*` (this goal package, incl. the Phase-6 plan
   amendments).

workstation (branch `development`, emoji + scope):

1. `✨ feat(user): own the 7-file two-stage firstboot suite + machine pull marker`  
   — `roles/user/{files/firstboot/,tasks/firstboot.yml,tasks/main.yml,
   tasks/assert.yml,defaults/main.yml,meta/argument_specs.yml,README.md}`,
   `local.yml`.
2. `🔥 chore(common): remove firstboot deployment (user role owns it)`  
   — `roles/common/{tasks/firstboot.yml,files/firstboot/,tasks/main.yml,
   defaults/main.yml,meta/argument_specs.yml,README.md}` deletions/edits.
3. `🔥 chore(scripts): retire the staged-bootstrap legacy relay`  
   — `scripts/{01-ansible-pull.sh,bootstrap.sh,syncopated-bootstrap-root.sh,
   syncopated-firstboot}` deletions (human decision #4, folded into this
   goal).
4. `✅ test(user): firstboot SSOT parity gate`  
   — `roles/user/tests/check_firstboot_parity.yml` (+ its docs/AGENTS
   wiring, if not folded into the docs commit).
5. `📝 docs: firstboot ownership moves to user role; two-stage parity map`  
   — `README.md`, `docs/{usage,bootstrap,overview,layering-architecture,
   end-to-end-validation}.md`, `AGENTS.md`, `docs/pdca/005-*` (includes the
   README:89 / README:5/:54 fixes from the findings above).
6. DEFERRED (proof obligation #5): `🔧 chore(vendor): re-pin osbuild
   submodule for two-stage firstboot` — only after the osbuild commits land;
   do not commit the current intermediate gitlink `ad7957e`.

yadm dotfiles (its own style — glyph form per recent history):

1. `✨ feat(ansible-pull): skip convergence when the firstboot machine marker exists`  
   — `bootstrap.d/02-ansible-pull.sh`, `AGENTS.md`.
2. `✅ test(ansible-pull): marker present/absent/force/env-path coverage`  
   — `tests/ansible.bats`.

Ordering constraint (goal.md, unchanged): osbuild 1–2 land before the
workstation commits are pushed as the reference sync source; workstation
commits may be authored in parallel; the yadm commits are independent; the
vendor re-pin (workstation 6) closes the wedge and must re-run the parity
gate green against the new pin (vendor block informational → identical).

---

## Rollback notes

- osbuild: revert the defaults commit alone restores today's unarmed
  profiles (stage-1 pull step self-skips with no conf).
- workstation: Steps 4/5 are one atomic behavioral unit; do not ship 5
  without 4 (firstboot would vanish from `common` with no owner).
- yadm: revert = remove the marker check; bootstrap returns to
  unconditional pull (safe on ISO machines, mildly redundant).
- The machine marker is never deleted by tooling; manual
  `rm ~/.initial-firstboot` (the primary workstation user's home — ADR-3
  phase-4 amendment; was `/root/.initial-firstboot` pre-amendment) or
  `_FORCE=1` is the documented way to re-converge.
