# Verification: component files as the only package data (component-files-only-tracker)

Recorded 2026-10-14 on `feature/backlog-remediation` (step 3 of
goals/backlog-remediation). Commands run from the repository root with
`.venv/bin/python` (pytest, passlib, jsonschema, pykickstart) and
`.venv/bin/ansible-playbook` (ansible-core plus ansible.utils).

| Done-condition check | Command | Result |
|---|---|---|
| No legacy component variables remain | `grep -rnE 'osbuild_components\b|osbuild_component_defs|system_packages|vars/packages' roles playbooks osbuild.yml` | No output (rc=1). Pass. |
| Playbook syntax | `ansible-playbook --syntax-check osbuild.yml composer_cli.yml playbooks/*.yml` | rc=0 for all six playbooks, including the thin import wrappers. Pass. |
| Python test suite | `.venv/bin/python -m pytest tests/ -q -p no:cacheprovider` | 292 passed, 6 skipped, 5 failed at this point in the branch. Details below. |
| Parity (package set vs deleted static TOMLs) | `pytest tests/test_component_parity.py` | 7 passed. The 4 baseline failures (extra `pykickstart`, `python3-passlib` from b66940c) were repaired by listing both in `ADDED_SINCE_BASELINE`. Pass. |
| Parity (blueprints byte-identical to baseline) | `pytest tests/test_intent_parity.py` | 19 passed after moving the `rocky-10-latest-*.toml` files out of the globbed `baseline/` into `baseline/build-selections/`. Pass. |
| Tracker tests | `pytest tests/test_package_tracker.py` | 72 passed. Pass. |
| Fragment naming (new, ISS-001) | `pytest tests/test_component_fragments.py` | 8 passed (4 directories x 2 directions). Pass. |
| Component schema | `python3 roles/osbuild/tests/validate_schema.py` | rc=0 on every component file. Pass. |

Remaining pytest failures, all present in the step 0 baseline of
goals/backlog-remediation and unrelated to this goal:

- `tests/test_openscap_tailoring.py::test_every_unselected_rule_exists[*]` (3
  cases): the host `ssg-rhel10` data stream has no
  `auditd_data_disk_error_action_stig`, `auditd_data_disk_full_action_stig`
  or `auditd_data_retention_num_logs` rules. Environmental: the unselected
  rule lists name rules that a newer SSG provides.
- `tests/test_manifest.py::test_example_depsolves_and_carries_the_tailoring[*]`
  (2 cases): `image-builder manifest` depsolve fails; the tests need a build
  host with network access (EPEL/COPR/packageKit reachability), as their
  skip markers document.

The TUI walkthrough (manual facts 26-30) and the tinybot image build
remain the user's hand-off checks.
