# Plan: backlog remediation (US-ISS-001..009)

Facts: [facts.md](facts.md). Decisions: [interview-result.json](interview-result.json).

## Solution approach

The work runs on the branch `feature/backlog-remediation`, created from `development`. Step 0 repairs the test environment and records a baseline. Each US-ISS item then gets its own step and its own commit, in order of increasing risk: hygiene changes first, then deletions, then new content, and the Fedora 44 scaffold last. Every step ends with a check that runs offline. Network checks (depsolve, repository contents) are separated out and marked as such.

Codebase findings that the plan depends on:

- **Fragments:** the `components/*.toml` files are fragments. `components.yml` collects the `.yml` files' `fragment:` keys into `_osbuild_bp_fragments`, `blueprint-components.toml.j2:40` appends each fragment, and `hardening.yml:69-73` reads `profile_id` and `datastream` from them.
- **Repository sources:** `sources.yml` reads the vars dictionary `osbuild_repo` (`vars/<Distro>.yml`), not `files/*/sources/*.toml`. `intent.yml:81` sets `osbuild_sources` to `[]`. Repositories reach depsolve only through `osbuild_extra_repo_urls`, which `components.yml` extends with each component's `repo_urls`.
- **NVIDIA repos on Fedora 43:** `fedora/43/.../nvidia.yml` puts the CUDA URL in `repo_urls`. It also writes `rpmfusion-nonfree-nvidia-driver.repo` in a `%post` script, which installs the repo file into the image and does not add it to depsolve. The NVIDIA provider check counts only `osbuild_extra_repo_urls`.
- **SKILL.md:** the `.claude/skills/syncopated/SKILL.md` copy is the newer one. It has the `add --all-targets` lines from commit 636e2c7, and the `.agents` copy does not.
- **Example profiles:** `tests/test_intent.py:37` already parametrizes over `profiles/examples/*.yml` (`intent_helpers.EXAMPLES`). Fact 29 needs verification only, plus `validate_schema.py`.
- **Baseline state:** `.venv` has no pytest, passlib or jsonschema, so every generation test fails. `test_component_parity` fails 4 cases because commit b66940c added `pykickstart` and `python3-passlib` without updating the baselines.

## Steps

### Step 0: Branch, environment and baseline

- `git flow feature start backlog-remediation`. Keep the untracked files from `git status` (`.zread/`, `osbuild*.png/svg/json`) out of every commit.
- `uv pip install --python .venv/bin/python -r requirements.txt`. This puts pytest, passlib, jsonschema and pykickstart into the venv that `ansible-playbook` runs from.
- Re-run the baseline and save the output: `.venv/bin/python -m pytest tests/ -q -p no:cacheprovider > goals/backlog-remediation/baseline-pytest.txt`, and `bats -r roles/osbuild/tests > goals/backlog-remediation/baseline-bats.txt`.
- If `test_component_parity::test_package_set_equals_static_blueprint` still fails only because `pykickstart` and `python3-passlib` were added, update the parity baseline to include those two packages. That baseline is in `goals/component-files-only-tracker/baseline/` or in the test's expected set. Commit this change separately as `test: refresh parity baseline for b66940c`.
- **Verify:** the baseline files exist. `test_manifest.py` failures are excluded from the comparison because that test needs a build host and network access. Every other failure is listed in `baseline-pytest.txt`.

### Step 1: ISS-009 (build-selections hygiene)

- Run `git mv` on the three `build-selections/rocky-10-latest-*.toml` files into `goals/standalone-workstation-hardening/baseline/`. The comments in `rocky/10/.../openscap-{cis-l2-workstation,hipaa,pci-dss}.yml` and `roles/osbuild/README.md` refer to them.
- Update those comments and the README to the new path.
- `git rm build-selections/build-fedora-workstation-20261003_191024.yaml`.
- In `.gitignore`, add `build-selections/*` and `!build-selections/.gitkeep`. Stage only these lines with `git apply --cached` on a patch that holds just the build-selections hunk, because the `.omm/` line is the user's uncommitted change and `git add -p` is interactive.
- **Verify:**
  - `git ls-files build-selections` prints only `.gitkeep`.
  - `touch build-selections/x.yaml && git status --porcelain build-selections` prints nothing; then `rm` the file.
  - `grep -rn "build-selections/rocky-10-latest" --exclude-dir=.git --exclude-dir=goals . --exclude=backlog.json` prints nothing.

### Step 2: ISS-007 (SKILL.md symlink and thin playbook wrappers)

- `cp .claude/skills/syncopated/SKILL.md .agents/skills/syncopated/SKILL.md`. This copies the newer file over the older one.
- Replace the `.claude` copy with a symlink: `ln -sfn ../../../.agents/skills/syncopated/SKILL.md .claude/skills/syncopated/SKILL.md`.
- Replace the contents of root `osbuild.yml` and `composer_cli.yml` with:
  ```yaml
  ---
  - name: Import playbooks/osbuild.yml
    ansible.builtin.import_playbook: playbooks/osbuild.yml
  ```
  `composer_cli.yml` gets the same form. The two pairs are byte-identical today. Before the change, check whether `playbooks/` resolves roles through `ansible.cfg` `roles_path` or relative to the playbook directory.
- **Verify:**
  - `test -L .claude/skills/syncopated/SKILL.md && cmp .claude/skills/syncopated/SKILL.md .agents/skills/syncopated/SKILL.md`.
  - `ansible-playbook --syntax-check osbuild.yml composer_cli.yml playbooks/*.yml`.
  - `grep -c import_playbook osbuild.yml composer_cli.yml` prints 1 for each file.

### Step 3: ISS-001 (delete legacy blueprints, add the orphan-fragment test)

- `git rm roles/osbuild/files/{fedora/43,rocky/10}/x86_64/workstation/*.toml`, then remove the empty directories. Before deleting, confirm that no task reads them with `grep -rn "workstation/" roles/osbuild/tasks roles/osbuild/defaults playbooks scripts tests`. Comments that read "Split from workstation/…toml" stay, because they record where the files came from.
- Add `tests/test_component_fragments.py`. For every `roles/osbuild/files/*/*/*/components/` directory it checks two things:
  - the set of `*.toml` files equals the set of `fragment:` values in that directory's `*.yml` files;
  - every `fragment:` value names a file that exists.
- Run the done-condition commands of `goals/component-files-only-tracker/` and write its `verification.md`. Fix a gap only when it is small, meaning a change of about one file. `goals/package-tracker-per-distro-components/` is out of scope: its work targets `infra.osbuild`, which will be forked after this project is complete.
- **Verify:**
  - `find roles/osbuild/files -path '*/workstation/*.toml'` prints nothing.
  - `pytest tests/test_component_fragments.py tests/test_component_parity.py tests/test_package_tracker.py -q` passes.
  - `goals/component-files-only-tracker/verification.md` exists.

### Step 4: ISS-003 and dead-file cleanup

- `git rm -r roles/osbuild/templates/etc/osbuild-composer/repositories/`. This removes the static `fedora-43.json` and all four `*.json.j2` templates.
- `git rm -r roles/osbuild/files/*/*/x86_64/sources/`.
- Fix the remaining references:
  - the `repo_keys.yml:10` comment;
  - `README.md:360`: drop the `osbuild_repo_config_template` row, and drop the variable from defaults if it is defined there;
  - `README.md:857`: rewrite the "add a source TOML" recipe to "add the URL to a component's `repo_urls`, or add an entry to `osbuild_repo` in `vars/<Distro>.yml`";
  - the `vars/AlmaLinux.yml:6` comment, reworded only if it refers to the deleted templates;
  - `SKILL.md`.
- **Verify:**
  - `test ! -d roles/osbuild/templates/etc/osbuild-composer/repositories`.
  - `find roles/osbuild/files -type d -name sources` prints nothing.
  - `grep -rnE "x86_64/sources|/sources/[a-z]|\.json\.j2.*repositor|osbuild-composer/repositories/|fedora-43\.json" --exclude-dir={.git,goals,.venv,.zread} --exclude=backlog.json .` prints nothing.
  - The full pytest suite shows no new failures compared with the baseline.

### Step 5: ISS-002 (NVIDIA provider mutual exclusion)

- Add `roles/osbuild/tasks/nvidia_providers.yml`. It classifies each URL in `osbuild_extra_repo_urls` into a provider with these regexes:
  - `cuda`: `developer\.download\.nvidia\.com/compute/cuda`
  - `negativo17`: `negativo17\.org/.*fedora-nvidia(?!-lts)`
  - `negativo17-lts`: `fedora-nvidia-lts`
  - `rpmfusion-nvidia`: `rpmfusion\.org/nonfree/.*/nvidia-driver`

  It then asserts that at most one distinct provider is present. The `fail_msg` lists every provider found, with its URL.
- Import the task file in `main.yml` after `sources.yml` and before `repo_preflight.yml`. It runs unconditionally, so `osbuild_repo_preflight: false` does not skip it.
- Extend `roles/osbuild/tests/validate_repo_preflight.yml` with a second play that includes `nvidia_providers.yml`. It runs once with a CUDA URL only, which passes, and once with CUDA plus an rpmfusion nvidia-driver URL, which fails.
- Add two cases to `preflight.bats` that run that play with `-e osbuild_extra_repo_urls=[...]`. The pass case uses `run` and checks `status -eq 0`; the fail case checks that the status is not 0 and that the output contains both provider names.
- The intent schema is not changed (fact 10).
- **Verify:**
  - `bats roles/osbuild/tests/preflight/preflight.bats` passes.
  - `git diff development -- schema/` prints nothing.
  - The F43 and Rocky 10 NVIDIA examples still generate. This shows that the `%post`-written rpmfusion repo file is not counted.

### Step 6: ISS-006 (hardening tests)

- Add `roles/osbuild/tests/hardening/scan.bats` and `audit-notify.bats`, following the stub-on-`PATH` pattern of `audit-warn.bats`.
  - `scan.bats` stubs `oscap` to exit 0 (pass), 2 (rule failures) and 1 (error), and checks the script's exit code and log line for each.
  - `audit-notify.bats` stubs `notify-send`, `ausearch` and `auditctl`, and covers three cases: no events, events found (notify-send is called with the expected summary) and ausearch error.
  - First read both scripts to find their real exit-code contracts.
- Add a pytest test, in `tests/test_component_fragments.py` or a new `tests/test_repo_hygiene.py`. For each `files/scripts/syncopated-<x>.sh` it checks that `tests/hardening/<x>.bats` exists.
- Add `roles/osbuild/tests/validate_hardening.yml`. It renders a hardened intent in `generate_only` mode and asserts that the injected files include `/etc/systemd/system/syncopated-audit-check.{service,timer}`, `/etc/xdg/autostart/syncopated-audit-notify.desktop` and `/etc/audit/auditd.conf`, and that `syncopated-audit-check.timer` is among the services.
- Add `import_playbook` lines to `roles/osbuild/tests/test.yml` for the validate playbooks: firstboot, kickstart, repo_preflight and hardening. Keep the existing role play.
- **Verify:**
  - `bats -r roles/osbuild/tests/hardening` passes.
  - `ansible-playbook -i roles/osbuild/tests/inventory roles/osbuild/tests/validate_hardening.yml` passes.
  - `ansible-playbook --syntax-check roles/osbuild/tests/test.yml` passes.

### Step 7: ISS-005 (passlib stays; hash-format tests)

- Leave `requirements.txt` and `passlib.yml` unchanged.
- Add a test to `tests/test_intent.py` that runs `ansible localhost -m debug -a "msg={{ 'x' | password_hash('sha512') }}"` with the venv and checks the output against `^\$6\$[./A-Za-z0-9]{1,16}\$[./A-Za-z0-9]{86}$`.
- Extend the existing kickstart assertion at `test_intent.py:147`. It writes the generated kickstart to a temporary file and runs `ksvalidator -v RHEL10` on it, or skips if `ksvalidator` is not installed. It also checks that the user `password` field in the generated blueprint matches the hash in the kickstart.
- **Verify:**
  - `git diff development -- requirements.txt roles/osbuild/tasks/passlib.yml` prints nothing.
  - `pytest tests/test_intent.py -q -k "hash or kickstart"` passes.

### Step 8: ISS-004a (AlmaLinux 10 parity, Fedora 43 syncopated)

- Copy `openscap-{cis-l2-workstation,hipaa,pci-dss}.{yml,toml}` and `gui-toolkit.yml` from `rocky/10` to `almalinux/10`. Then make these changes:
  - **Datastream:** the fragments' `datastream =` line names the AlmaLinux 10 data stream. Confirm the file name by downloading AlmaLinux 10 `scap-security-guide` and listing it (`dnf download --repofrompath ... scap-security-guide && rpm -qlp`). The expected name is `ssg-almalinux10-ds.xml`; the fallback is `ssg-rhel10-ds.xml` if AlmaLinux ships the RHEL content.
  - **gui-toolkit repos:** replace the Rocky CRB URL with the AlmaLinux 10 CRB URL (`https://repo.almalinux.org/almalinux/10/CRB/x86_64/os/`) and keep the EPEL 10 URL.
  - **Comments:** retarget the header comments to AlmaLinux 10.
- Add almalinux variants to the `profile` parametrization in `tests/test_openscap_tailoring.py` if it is keyed by component path.
- **Fedora 43 syncopated:** `curl -sf https://download.copr.fedorainfracloud.org/results/b08x/syncopated/fedora-43-x86_64/repodata/repomd.xml`, using the URL from `vars/Fedora.yml:80`.
  - If the request succeeds, add `fedora/43/x86_64/components/syncopated.yml`, modeled on the AlmaLinux one, with that `repo_urls` entry and its fragment if needed.
  - Otherwise, record in `verification.md` that the component was skipped.
- **Verify:**
  - Fact 3's test passes for almalinux/10.
  - A temporary AlmaLinux 10 intent with each `hardening` value generates a blueprint that contains the matching `profile_id`. Add this case to `test_intent_parity.py` or `test_intent.py`.
  - Manual network check for fact 16: `python3 scripts/package_tracker.py verify --target almalinux/10/x86_64 gui-toolkit` resolves every package. The tracker queries `BASE_REPOS["almalinux/10"]` plus the component's `repo_urls` (EPEL 10). Also run `verify --target almalinux/10/x86_64` on each `openscap-*` component.
  - If Fedora 43 `syncopated.yml` is added: `package_tracker.py verify --target fedora/43/x86_64 syncopated`.

### Step 9: ISS-004b and ISS-008 (Fedora 44 scaffold and Fedora examples)

- Create `roles/osbuild/files/fedora/44/x86_64/{components,frames}/` by copying `fedora/43`. Replace `fedora43`, `Fedora_43`, `/43/` and `fedora-43` with their 44 equivalents in `repo_urls` and fragments. Do not create a `sources/` directory.
- Make `vars/Fedora.yml` version-aware. Replace the hardcoded `43` in `osbuild_repo` URLs and key paths with `{{ _osbuild_distro_major_version }}`, as the obsolete F44 plan intended. `distribution-gpg-keys` on this host has `fedora-44-primary` and the rpmfusion fedora-44 keys. `image-builder list` includes `fedora-44`.
- Add a `"fedora/44"` entry to `BASE_REPOS` in `scripts/package_tracker.py`. It mirrors `fedora/43`, using `releases/44/Everything`, `updates/44/Everything` and `copr .../fedora-44-x86_64`. Add a `tests/test_package_tracker.py` case that checks `repo_profile("fedora/44/x86_64")` and checks that `discover_targets` lists `fedora/44/x86_64`.
- Check Fedora 44 package availability with the tracker: `python3 scripts/package_tracker.py verify --target fedora/44/x86_64`. For each package that does not resolve, either fix the component file (rename it to the F44 name, or remove it with `package_tracker.py remove --target fedora/44/x86_64 …`) or record it in `goals/fedora-44-blueprint/verification.md` with the reason. Run the verify command again until it reports no unresolved packages, except the ones recorded.
- Add four examples, modeled on the existing AlmaLinux and Rocky examples: `profiles/examples/fedora-{43,44}-workstation{,-nvidia}.yml`, with `distro: fedora-43` and `distro: fedora-44`.
- Update the generated-output baselines that the parity tests require for new examples, or exclude Fedora from tests that are pinned to the Rocky and AlmaLinux baselines. Check what `test_intent_parity.py` keys on.
- Rewrite `goals/fedora-44-blueprint/verification.md` against the scaffold-without-sources design. The goal's original plan, which uses build-selections and a dedicated playbook, is replaced by the intent example. Record each original check as replaced, passed or failed.
- **Verify:**
  - `.venv/bin/python roles/osbuild/tests/validate_schema.py profiles/examples/*.yml` passes, or the script's actual CLI is used.
  - `pytest tests/test_intent.py -q` passes and includes the 4 new examples.
  - Generating both F44 examples writes a blueprint and a build script, and `shellcheck` passes on the build script.
  - `python3 scripts/package_tracker.py verify --target fedora/44/x86_64` reports no unresolved packages beyond those recorded in `verification.md`. This needs network access.
  - `pytest tests/test_package_tracker.py -q` passes, including the `fedora/44` case.

### Step 10: Final gate, backlog.json and verification

- Run the full suite:
  - `.venv/bin/python -m pytest tests/ -q`
  - `bats -r roles/osbuild/tests`
  - `ansible-playbook --syntax-check osbuild.yml composer_cli.yml playbooks/*.yml`

  Compare the results with the baseline from step 0. Allowed differences: new passing tests, and `test_manifest.py` cases that need a build host.
- In `backlog.json`, add `status` and `resolution_note` to each US-ISS item:
  - 001: reframed (fragments kept)
  - 002: reframed (assertion only)
  - 003: done (all repository templates deleted)
  - 004: done, with the Fedora 43 syncopated outcome
  - 005: reframed (passlib kept)
  - 006, 007, 008 and 009: done

  Strip the `[cite: 1]` artifacts from the fields that change. Ask before committing `backlog.json`, because it is untracked today.
- Write `goals/backlog-remediation/verification.md` with one row per fact: the fact, the command, and the result.
- Leave `feature/backlog-remediation` unmerged. Merging and pushing are the user's decision.

## Risks and open questions

- **AlmaLinux 10 SCAP data stream name.** If AlmaLinux ships no `ssg-almalinux10-ds.xml` and the RHEL profile IDs differ, the CIS-L2, HIPAA and PCI-DSS `openscap_unselected` rule lists may name rules that do not exist. `test_openscap_tailoring.py` checks rule IDs only against the host's `ssg-rhel10`, so a wrong rule ID would pass that test.
- **Fedora 44 package availability.** Fedora 43 component packages may be renamed or missing on F44. `package_tracker.py verify --target fedora/44/x86_64` checks this in step 9. The command needs network access and `dnf`, so its output is recorded in `goals/fedora-44-blueprint/verification.md`. The offline pytest suite does not run it.
- **Parameterizing `vars/Fedora.yml`.** This could change Fedora 43 output. The parity baselines must show no difference for F43.
- **Thin playbook wrappers and roles.** `import_playbook` from the repository root resolves roles relative to `playbooks/`. If `ansible.cfg` does not set `roles_path`, the root wrapper still works, because the imported play resolves roles relative to its own directory. The syntax check confirms this.
- **Unrelated working-tree changes.** `.zread/` and `osbuild*.png/svg/json` are untracked and never staged. `.gitignore` has an uncommitted `.omm/` entry. Step 1 stages only its own `build-selections` lines with `git apply --cached` and leaves the `.omm/` line unstaged.
