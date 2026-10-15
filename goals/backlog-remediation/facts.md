# Facts: backlog remediation (US-ISS-001..009)

1. All work is on the git-flow branch feature/backlog-remediation, which branches from development. Each US-ISS item has at least one commit, and each commit message names its US-ISS id.
2. ISS-001: No .toml file exists under roles/osbuild/files/*/*/x86_64/workstation/.
3. ISS-001: Every .toml file under roles/osbuild/files/*/*/x86_64/components/ is named by the `fragment:` key of a .yml file in the same directory, and every `fragment:` value names a file that exists.
4. ISS-001: A pytest test enforces fact-3. It fails when a fragment has no .yml file that names it, or when a `fragment:` key names a missing file.
5. ISS-001: tests/test_component_parity.py and tests/test_package_tracker.py pass with no new failures compared with the development branch.
6. goals/component-files-only-tracker/verification.md exists and records the result of every command in that goal's done condition. Any check that still fails is listed with its error. (goals/package-tracker-per-distro-components is out of scope; it targets infra.osbuild, which will be forked after this project is complete.)
7. ISS-002: The role has a preflight assertion that fails the play when the resolved repository URL list contains more than one NVIDIA driver provider: CUDA (developer.download.nvidia.com/compute/cuda), negativo17 nvidia, negativo17 nvidia-lts, or rpmfusion nonfree nvidia-driver.
8. ISS-002: The assertion's failure message names every conflicting provider it found.
9. ISS-002: roles/osbuild/tests/preflight/preflight.bats and validate_repo_preflight.yml each have one case that passes with a single NVIDIA provider and one case that fails with two.
10. ISS-002: The intent schema has no new NVIDIA driver-provider selector.
11. ISS-003: roles/osbuild/templates/etc/osbuild-composer/repositories/ no longer exists. The static fedora-43.json and every *.json.j2 repository template are removed from git.
12. Unused-file cleanup: no roles/osbuild/files/*/*/x86_64/sources/ directory exists. Before deletion, a grep confirms that no task, template, playbook, script or test reads those files.
13. No remaining file refers to a deleted sources/*.toml or repositories/* path. This includes the comment in roles/osbuild/tasks/repo_keys.yml and the docs and SKILL.md. Files under goals/ and backlog.json are excluded.
14. ISS-004: roles/osbuild/files/almalinux/10/x86_64/components/ contains openscap-cis-l2-workstation.yml, openscap-hipaa.yml and openscap-pci-dss.yml, each with its .toml fragment. The fragments name the AlmaLinux 10 SCAP datastream.
15. ISS-004: An AlmaLinux 10 intent with hardening set to cis-l2-workstation, hipaa or pci-dss renders a blueprint that contains the matching OpenSCAP profile_id.
16. ISS-004: roles/osbuild/files/almalinux/10/x86_64/components/gui-toolkit.yml exists, and every package it lists resolves in the AlmaLinux 10 repositories. *(manual)*
17. ISS-004: roles/osbuild/files/fedora/43/x86_64/components/syncopated.yml exists if the syncopated repository serves a Fedora 43 tree. If it does not, verification.md records that the component was skipped and why. *(manual)*
18. ISS-004: roles/osbuild/files/fedora/44/x86_64/ contains components/ and frames/ and no sources/ directory. Fedora 44 repository data in roles/osbuild/vars/Fedora.yml lets an F44 intent render a blueprint.
19. ISS-004: goals/fedora-44-blueprint/verification.md records the result of every check in that goal's plan, updated for the scaffold-without-sources decision.
20. ISS-005: passlib stays in requirements.txt, and roles/osbuild/tasks/passlib.yml is unchanged.
21. ISS-005: A pytest test hashes a password with Ansible's password_hash('sha512') on the controller Python and checks that the result matches ^\$6\$[./A-Za-z0-9]{1,16}\$[./A-Za-z0-9]{86}$.
22. ISS-005: A rendered kickstart contains each user's hash as `--iscrypted` and passes ksvalidator. The rendered blueprint has the same hash in its user `password` field.
23. ISS-006: roles/osbuild/tests/hardening/ contains scan.bats and audit-notify.bats. They use stub oscap, notify-send, ausearch and auditctl binaries, and cover the pass, fail and error exit paths of syncopated-scan.sh and syncopated-audit-notify.sh.
24. ISS-006: Every script in roles/osbuild/files/scripts/ has a matching .bats file in roles/osbuild/tests/hardening/, and a pytest test enforces this.
25. ISS-006: roles/osbuild/tests/validate_hardening.yml asserts that a hardened render injects syncopated-audit-check.service, syncopated-audit-check.timer, syncopated-audit-notify.desktop and auditd.conf. roles/osbuild/tests/test.yml imports it next to the firstboot, kickstart and preflight validations.
26. ISS-007: .agents/skills/syncopated/SKILL.md contains the 6 extra lines from the .claude copy. .claude/skills/syncopated/SKILL.md is a relative symlink to ../../../.agents/skills/syncopated/SKILL.md.
27. ISS-007: Root osbuild.yml and composer_cli.yml each contain only an ansible.builtin.import_playbook of playbooks/osbuild.yml and playbooks/composer_cli.yml respectively, and both pass ansible-playbook --syntax-check.
28. ISS-008: profiles/examples/ contains fedora-43-workstation.yml, fedora-43-workstation-nvidia.yml, fedora-44-workstation.yml and fedora-44-workstation-nvidia.yml.
29. ISS-008: A pytest test parametrized over profiles/examples/*.yml validates every example against schema/intent.schema.json, so a new example file is tested without a code change.
30. ISS-009: `git ls-files build-selections` prints only build-selections/.gitkeep.
31. ISS-009: Every build-selections file that a test, goal or doc refers to is moved to goals/standalone-workstation-hardening/baseline/, and those references point to the new path. The other build-selections files are removed with git rm.
32. ISS-009: .gitignore contains build-selections/* and !build-selections/.gitkeep. A new file written to build-selections/ does not appear in git status.
33. `python3 -m pytest tests/ -q` passes, `bats roles/osbuild/tests/**/*.bats` passes, and ansible-playbook --syntax-check passes for osbuild.yml, composer_cli.yml and every file in playbooks/.
34. backlog.json gives each US-ISS item a `status` (done, reframed or skipped) and a `resolution_note`. The note records the corrected premise for ISS-001, ISS-002, ISS-003 and ISS-005.
35. goals/backlog-remediation/verification.md lists each fact with the command or check that proves it and its result.
