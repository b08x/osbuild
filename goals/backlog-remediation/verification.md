# Verification: backlog remediation (US-ISS-001..009)

Branch `feature/backlog-remediation` (12 commits from `development`, each
naming its US-ISS id). All commands run 2026-10-14 from the repository root
with `.venv/bin/python` (pytest 8, passlib, jsonschema, pykickstart,
ansible-core 2.18 plus the ansible.utils 6.1.1 collection installed in step 0).

## Gates (done condition)

| Check | Command | Result |
|---|---|---|
| Python suite | `.venv/bin/python -m pytest tests/ -q -p no:cacheprovider` (final-pytest.txt) | 355 passed, 6 skipped, 10 failed. Baseline (step 0): 287 passed, 10 failed. Every baseline failure except the allowed classes was repaired; see "Failure accounting" below. |
| BATS suite | `bats -r roles/osbuild/tests` (final-bats.txt) | 96 ok, 0 failed (baseline: 84 ok). The +12 are the scan/notify hardening cases and the NVIDIA provider play cases. |
| Playbook syntax | `ansible-playbook --syntax-check osbuild.yml composer_cli.yml playbooks/*.yml` | rc=0 for all six files. |
| build-selections | `git ls-files build-selections` | prints only `build-selections/.gitkeep`. |
| Templates and sources gone | `test ! -d roles/osbuild/templates/etc/osbuild-composer/repositories`; `fd sources roles/osbuild/files --type directory` | both print nothing. |
| SKILL.md | `test -L .claude/skills/syncopated/SKILL.md && cmp .claude/skills/syncopated/SKILL.md .agents/skills/syncopated/SKILL.md` | symlink, identical content. |
| Package availability | `python3 scripts/package_tracker.py verify --target fedora/44/x86_64` | 286/286 available after two F44 renames (see fact 18). `verify --target almalinux/10/x86_64 gui-toolkit` 14/14, `openscap-*` 11/11, 5/5, 11/11. |

### Failure accounting (final run vs step-0 baseline)

| Failure | Class |
|---|---|
| `test_manifest.py::test_example_depsolves_and_carries_the_tailoring[almalinux-10-2-workstation{,-nvidia}]` (2) | Present in the baseline; needs a build host with network (image-builder manifest). Allowed. |
| `test_manifest.py::test_example_depsolves_and_carries_the_tailoring[fedora-44-workstation{,-nvidia}]` (2) | New examples of the same build-host class; the depsolve aborts before resolving any package, as it does for the almalinux baseline cases. Allowed. |
| `test_openscap_tailoring.py::test_every_unselected_rule_exists[*-rocky/10]` (3) | Present in the baseline: the host `ssg-rhel10` data stream lacks `auditd_data_disk_error_action_stig`, `auditd_data_disk_full_action_stig` and `auditd_data_retention_num_logs`. Environmental (a newer scap-security-guide on the controller fixes it). |
| `test_openscap_tailoring.py::test_every_unselected_rule_exists[*-almalinux/10]` (3) | The step-8 target parametrization runs the identical `openscap_unselected` lists (byte-copied from Rocky 10) against the same host data stream, so the same three rules fail as in the baseline rocky cases. Same root cause, same environmental fix. |

Everything else that failed in the baseline was repaired: the four
`test_component_parity` cases (b66940c packages listed in
ADDED_SINCE_BASELINE), `test_too_small_declared_disk_fails_at_generation`
(regex now allows Ansible's line wrap between the number and GiB), and the
suite-wide generation errors from the missing `ansible.utils` collection.

## Facts, one row each

| # | Fact | Evidence (command -> result) |
|---|---|---|
| 1 | All work on feature/backlog-remediation; each US-ISS item has a commit naming its id | `git log --oneline development..HEAD` -> 12 commits (b854e23..fce0f30), every message names its US-ISS id; ISS-001, 002, 004, 005 also have follow-up commits. |
| 2 | No .toml under files/*/*/x86_64/workstation/ | `fd -e toml . roles/osbuild/files | grep "workstation/"` -> no output (the workstation/ directories were removed with their files; the remaining hits are openscap component fragments and the frames/workstation.toml frame). |
| 3 | Every components/*.toml is named by a fragment: key and vice versa | `pytest tests/test_component_fragments.py` -> 10 passed (5 component dirs x 2 directions). |
| 4 | A pytest test enforces fact 3 both directions | tests/test_component_fragments.py::test_every_fragment_is_named_by_a_yml_file and ::test_every_fragment_value_names_an_existing_file; verified by construction and listed as passing. |
| 5 | test_component_parity and test_package_tracker pass with no new failures | final run: all 7 parity cases and all 71 tracker cases pass (the 4 baseline parity failures were repaired in b854e23). |
| 6 | component-files-only-tracker verification.md exists with every done-condition command | goals/component-files-only-tracker/verification.md, written in step 3: legacy-var grep clean, six playbooks pass --syntax-check, suite results with the remaining failures listed with their errors. |
| 7 | Preflight assertion fails on >1 NVIDIA provider | roles/osbuild/tasks/nvidia_providers.yml, imported unconditionally in main.yml between sources.yml and repo_preflight.yml; preflight.bats case 10 fails the play with CUDA + rpmfusion URLs. |
| 8 | The failure message names every conflicting provider | fail_msg lists each provider with its URLs; preflight.bats case 10 asserts both `cuda` and `rpmfusion-nvidia` appear in the output. |
| 9 | preflight.bats and validate_repo_preflight.yml each have a one-provider pass case and a two-provider fail case | preflight.bats cases 9-10 (pass: single CUDA; fail: CUDA + rpmfusion); validate_repo_preflight.yml's second play runs nvidia_providers.yml under `-e nvidia_provider_check=true`. Both pass. |
| 10 | Intent schema has no NVIDIA provider selector | `grep -i nvidia schema/intent.schema.json` -> nothing. The only schema change on the branch widens the hardening distro pattern to almalinux-10.x (ISS-004); no selector was added. |
| 11 | templates/etc/osbuild-composer/repositories/ gone | `git log --oneline -- roles/osbuild/templates/etc/osbuild-composer/repositories` -> removed in 91fbe71; `test ! -d` passes. |
| 12 | No files/*/*/x86_64/sources/ dir; deletion grep first | grep over tasks/defaults/playbooks/scripts/tests for `x86_64/sources`, `/sources/`, `.json.j2.*repositor`, `osbuild-composer/repositories/`, `fedora-43.json` found only comments and README rows; the directories are gone (`fd sources roles/osbuild/files --type directory` -> nothing). |
| 13 | No remaining file refers to deleted sources/repositories paths | the same grep over the working tree (goals/, backlog.json excluded) -> no output. SKILL.md needed no change (its `sources[...]` mentions are osbuild manifest keys). |
| 14 | AlmaLinux 10 has the three openscap components with fragments naming the AlmaLinux datastream | `ls roles/osbuild/files/almalinux/10/x86_64/components/openscap-*` -> yml + toml pairs; fragments say `datastream = "/usr/share/xml/scap/ssg/content/ssg-almalinux10-ds.xml"`, confirmed by downloading scap-security-guide-0.1.82-2.el10_2 and listing the RPM. |
| 15 | An AlmaLinux 10 hardened intent renders the matching profile_id | `pytest tests/test_intent.py::test_almalinux_10_hardening_selects_the_matching_profile` -> 3 passed (profile_id, datastream and /etc/sysconfig/syncopated-scan checked per profile). Required widening schema/intent.schema.json's hardening distro pattern to `^(rocky|almalinux)-10\.[0-9]+$`; the bad-intent mutation test now uses fedora-43, which stays rejected. |
| 16 | gui-toolkit.yml exists and every package resolves *(manual)* | `python3 scripts/package_tracker.py verify --target almalinux/10/x86_64 gui-toolkit` -> 14/14 available (AlmaLinux 10 CRB + EPEL 10). |
| 17 | fedora/43 syncopated.yml exists iff the copr serves an F43 tree *(manual)* | `curl -sfL .../results/b08x/syncopated/fedora-43-x86_64/repodata/repomd.xml` -> 200, but the primary.xml holds `packages="0"` and the chroot directory has no build artifacts. Component skipped: nothing would resolve; recorded here per the fact. |
| 18 | fedora/44 has components/ and frames/, no sources/; Fedora.yml lets an F44 intent render | `ls roles/osbuild/files/fedora/44/x86_64` -> components frames; vars/Fedora.yml URLs use `{{ _osbuild_distro_major_version }}`; both F44 examples generate in the final suite (pytest tests/test_intent.py includes them; 4 manifest depsolve aside). liberation-fonts -> liberation-fonts-all, gnome-themes-extra dropped (retired), tracker verify 286/286. |
| 19 | fedora-44-blueprint verification.md records every original check | goals/fedora-44-blueprint/verification.md: each step marked passed / replaced (build-selections + dedicated playbook -> example intent) with evidence. |
| 20 | passlib stays; passlib.yml unchanged | `git diff development -- requirements.txt roles/osbuild/tasks/passlib.yml` -> empty. |
| 21 | pytest hashes with password_hash('sha512') and checks the format | tests/test_intent.py::test_password_hash_on_the_controller_is_sha512_crypt -> passes. Correction recorded: passlib emits a varying `rounds=NNNN$` segment, so the accepted format is `^\$6\$(rounds=\d+\$)?[./A-Za-z0-9]{1,16}\$[./A-Za-z0-9]{86}$`. |
| 22 | Kickstart carries --iscrypted, passes ksvalidator; blueprint carries the same hash | test_only_the_hash_reaches_the_blueprint (20 cases incl. ksvalidator -v RHEL10; skips where ksvalidator is absent): passes. |
| 23 | hardening/ contains scan.bats and audit-notify.bats, stubbed, pass/fail/error paths | `bats roles/osbuild/tests/hardening/scan.bats roles/osbuild/tests/hardening/audit-notify.bats` -> 10 ok. Correction recorded: no hardening script calls ausearch or auditctl, so those stubs do not apply; the notify tests stub id/grep/head/notify-send on a controlled PATH and cover notification, silence and exit 1. |
| 24 | Every files/scripts/*.sh has a matching bats file, enforced by pytest | tests/test_repo_hygiene.py -> 3 passed (scan, audit-notify, audit-warn). |
| 25 | validate_hardening.yml asserts the four injected files and the timer; test.yml imports all validations | `ansible-playbook -i roles/osbuild/tests/inventory roles/osbuild/tests/validate_hardening.yml` -> "The hardened blueprint injects the audit policy files and the timer", failed=0; test.yml imports firstboot, kickstart, repo_preflight and hardening; `--syntax-check roles/osbuild/tests/test.yml` passes. |
| 26 | SKILL.md carries the 6 newer lines; .claude is a relative symlink | `diff` before the copy showed the --all-targets lines only in the .claude copy; after: `.claude/skills/syncopated/SKILL.md` -> `../../../.agents/skills/syncopated/SKILL.md`, cmp identical. |
| 27 | Root playbooks are single import_playbook entries passing --syntax-check | `grep -c import_playbook osbuild.yml composer_cli.yml` -> 1 each; syntax check rc=0 (commit a74fa82). |
| 28 | profiles/examples has the four Fedora examples | `ls profiles/examples/fedora-4*` -> fedora-43-workstation{,-nvidia}.yml, fedora-44-workstation{,-nvidia}.yml. |
| 29 | A schema test parametrized over profiles/examples/*.yml validates every example | test_intent.py validates each example against intent.schema.json via jsonschema (parametrized over EXAMPLES): 13 examples pass, no code change needed for the new ones. |
| 30 | `git ls-files build-selections` prints only .gitkeep | Verified: prints only `build-selections/.gitkeep`. |
| 31 | Referred-to build-selections files moved; references updated | git mv to goals/standalone-workstation-hardening/baseline/build-selections/; the three openscap component headers and README point there; grep for the old path over the tree (goals excluded) -> nothing. |
| 32 | .gitignore ignores new build-selections files | .gitignore has `/build-selections/*` and `!/build-selections/.gitkeep`; `touch build-selections/x.yaml && git status --porcelain build-selections` -> no output (verified in step 1; only the build-selections hunk was staged, the user's .omm/ line stays unstaged). |
| 33 | Full suites pass (baseline exceptions above) | See the gates table: pytest 355/6/10 (all 10 accounted for), bats 96 ok, syntax-check rc=0. |
| 34 | backlog.json carries status + resolution_note per US-ISS item, corrected premises recorded | jq over backlog.json -> 001 reframed, 002 reframed, 003 done, 004 done (+F43 syncopated outcome), 005 reframed, 006-009 done; each resolution_note records the corrected premise (fragments, URL-list-only repos, passlib). The new fields carry no [cite] artifacts. backlog.json stays uncommitted pending the user's approval. |
| 35 | This file lists each fact with its command and result | This table. |

## Manual checks (goal.md)

- AlmaLinux gui-toolkit resolution: verified with package_tracker (14/14).
- Fedora 43 syncopated outcome: repomd.xml probe returns 200 but the tree
  is empty (`packages="0"`); the component is skipped and recorded here and
  in the ISS-004 resolution_note.

## Not done / left to the user

- The two `test_manifest` classes need a build host with network (they run
  `image-builder manifest`); run them on gir.
- The three SSG rule ids need a newer scap-security-guide on the controller
  than the installed ssg-rhel10 content.
- The TUI walkthrough (component-files-only-tracker manual facts) and a real
  image build on tinybot.
- Merging and pushing `feature/backlog-remediation`; committing backlog.json.
