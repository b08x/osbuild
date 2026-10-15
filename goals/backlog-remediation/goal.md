# Goal: backlog remediation (US-ISS-001..009)

Resolve the nine remediation items in `backlog.json` on the branch `feature/backlog-remediation`. Items whose premise the codebase disproved are reframed instead of carried out as written: the component `.toml` fragments are kept, ISS-002 becomes an NVIDIA provider assertion, and passlib is kept. Unused repository files are deleted, AlmaLinux 10 is brought to parity with Rocky 10, Fedora 44 is scaffolded, and hardening tests are added. Package availability is checked with `scripts/package_tracker.py verify`.

- Shared understanding: [facts.md](facts.md) (35 accepted facts; verification flags in [facts.meta.json](facts.meta.json))
- Execution plan: [plan.md](plan.md) (steps 0–10; step 0 repairs `.venv` and records the test baseline)
- Interview record: [interview-result.json](interview-result.json)

## Done condition

Every fact with `automatedVerification: true` holds. The evidence is recorded in `goals/backlog-remediation/verification.md`, one row per fact, and includes:

- `.venv/bin/python -m pytest tests/ -q`, `bats -r roles/osbuild/tests` and `ansible-playbook --syntax-check osbuild.yml composer_cli.yml playbooks/*.yml` all pass. The only failures allowed are failures present in the step 0 baseline and `test_manifest.py` cases that need a build host.
- `git ls-files build-selections` prints only `.gitkeep`.
- The `repositories/` template directory and every `sources/` directory are gone.
- `.claude/skills/syncopated/SKILL.md` is a symlink.
- `package_tracker.py verify` runs for `fedora/44/x86_64` and for AlmaLinux 10 `gui-toolkit`. Any package that does not resolve is recorded in `verification.md`.

The manual facts (16: AlmaLinux gui-toolkit resolution; 17: the Fedora 43 syncopated outcome) are checked with `package_tracker.py verify` and a copr `repomd.xml` probe. Claude does not merge or push the branch. Committing `backlog.json` needs the user's approval.
