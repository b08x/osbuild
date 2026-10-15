# Verification: Fedora 44 blueprint generation

Recorded 2026-10-14 on `feature/backlog-remediation` (step 9 of
goals/backlog-remediation). The original plan for this goal (build-selections
manifest + a dedicated playbook) is replaced by the scaffold-without-sources
design: Fedora 44 ships as component files plus an example intent, and every
blueprint is generated through `playbooks/build.yml`.

| Original plan step | Status | Evidence |
|---|---|---|
| Templatize the repository URLs in `vars/Fedora.yml` | Replaced as designed, then passed | The hardcoded `43`/`f43`/`fedora43`/`Fedora_43` tokens in every `osbuild_repo` URL and key path now use `{{ _osbuild_distro_major_version }}` (the variable the role already derives from `osbuild_distro`), not the plan's `osbuild_distro.split('-')[1]` expression. `test_intent_parity.py` shows no Fedora 43 output difference: the parity baselines are byte-identical and the F43 examples still generate. |
| Create `playbooks/osbuild-fedora-workstation-gx-test.yml` from the build-selections manifest | Replaced | The build-selections manifest was removed with US-ISS-009; per-variant ISO playbooks were retired earlier. The Fedora 44 request is now an example intent: `profiles/examples/fedora-44-workstation.yml` and `fedora-44-workstation-nvidia.yml`, validated against `schema/intent.schema.json` by the parametrized pytest schema test (a new example needs no code change). |
| Run the playbook, generate `.toml` + build script | Passed | `pytest tests/test_intent.py` generates both F44 examples through `tests/generate.yml` (the role's generate_only path); the blueprint, build script and credentials files are written. |
| `shellcheck` on the generated build script | Passed | `test_build_script_passes_shellcheck` runs shellcheck over the generated `build-fedora-44-workstation*.sh` as part of the suite. |
| `image-builder manifest` depsolve | Not run here | Needs a build host with network access; `tests/test_manifest.py` performs it on the builder. `scripts/package_tracker.py verify --target fedora/44/x86_64` was run instead: after renaming `liberation-fonts` to `liberation-fonts-all` (F44 split the Liberation fonts into per-family packages) and dropping `gnome-themes-extra` (retired with GNOME 49's legacy theme content), it reports 286/286 available. |

## Package availability on Fedora 44 (recorded per the backlog plan)

- `liberation-fonts` (fonts component): renamed to `liberation-fonts-all`,
  which pulls mono, sans and serif like the F43 meta package did.
- `gnome-themes-extra` (gnome-desktop component): retired on F44, no
  replacement in the Fedora repos; the entry is commented out in the F44
  component with the reason.

## Scaffold layout

`roles/osbuild/files/fedora/44/x86_64/` contains `components/` and `frames/`
and no `sources/` directory. `scripts/package_tracker.py` gained the
`fedora/44` entry in `BASE_REPOS` (releases/44/Everything, updates/44 and the
copr `fedora-44-x86_64` chroot), and `tests/test_package_tracker.py` asserts
`repo_profile("fedora/44/x86_64")` and that `discover_targets` lists the
target.
