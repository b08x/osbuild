# AGENTS.md

## OSBuild Image Builder Repository

This repository builds custom workstation images for Fedora, AlmaLinux, and Rocky Linux using Red Hat `image-builder` and `osbuild`. It supports traditional ISO builds (through intents) and bootc container images, following a three-layer architecture: base image → host → user (dotfiles).

## Quick Commands for Agents

### Essential Commands

The root `Justfile` is the command interface; `just` lists every recipe
(groups `build`, `pkg`, `setup`, `test`). Playbook recipes run on the builder
`tinybot` (the only active host in the `builder` group; `gir` is commented
out in `inventory/hosts.yml` — re-enable it there before `just host=gir`). Build
recipes build inside the play (`-e osbuild_only_generate=false`), never prompt,
and pass trailing arguments to `ansible-playbook` (`just bootc --check`).

**Controller Setup**
```bash
just setup          # .venv + requirements.txt, requirements.yml collections, bundle install (exits 1 unless ruby -v matches .ruby-version)
just doctor         # bats, shellcheck, ansible-lint, rsync, ssh, vagrant, ksvalidator
just check-host     # ssh, passwordless sudo, image-builder on the builder
```

**Build ISO from Intent**
```bash
just iso <name>     # ansible-playbook playbooks/build.yml -e @profiles/<name>.yml -e osbuild_only_generate=false
just intents        # names from profiles/ (local) and profiles/examples/ (example)
just fetch <name>   # rsync <builder>:/var/tmp/osbuild-images/<intent.name>-* to ./dist/
```

**Other Images**
```bash
just bootc          # ansible-playbook playbooks/osbuild.yml
just qcow2          # playbooks/osbuild.yml -e osbuild_build_bootc=false -e osbuild_image_type=qcow2
just cuda-container # playbooks/osbuild-rocky-cuda-container.yml, then podman load on the builder
just vagrant        # playbooks/osbuild-fedora44-vagrant.yml
just vagrant-add    # fetch the box, then vagrant box add syncopated/fedora44-minimal
```

**Package Management**
```bash
just pkg-tui
just pkg list --target rocky/10/x86_64
just pkg-search nvidia
just pkg add --target rocky/10/x86_64 base htop --verify
just pkg remove --target rocky/10/x86_64 base htop
just pkg-verify rocky/10 base
just pkg-verify-all  # every target; not part of ci-test
```

**Test Suites**
```bash
just test            # test-py, test-bats, test-role, test-ruby, test-features
just lint            # ansible-lint, rubocop, shellcheck, validate-intents
just ci-lint         # lint + just --fmt --check --unstable + recipe list check
just ci-test         # test
just test-manifest; just test-vm <iso>; just mutant   # outside test / ci-test
```

**Verify Intent Schema**
```bash
just validate-intents   # every profiles/examples/*.yml against schema/intent.schema.json
```

## Architecture Overview

### Repository Layers

1. **Base Image** (`this repository`): Composes correctness into the machine before it exists
   - `osbuild.yml` - Bootc / VM image playbook
   - `Justfile` - Command interface for builds, tests, package tracking, setup
   - `playbooks/build.yml` - Universal installer ISO builder

2. **Host** (`workstation` repository): Converges the running machine into correctness after it exists
   - Post-install configuration via `ansible-pull`

3. **User** (`dotfiles`): Manages user layer (yadm)

### Three-Repository Stack

| Layer | Repository | Purpose |
|-------|------------|---------|
| 0 — base image | `osbuild` (this repo) | An intent into a blueprint, build script, and bootable ISO |
| 1 — host | `workstation` | An installed system into a converged one |
| 2 — user | dotfiles (yadm) | A converged host into a user environment |

### Component-Based Architecture

**Component Files** (`roles/osbuild/files/<distro>/<major>/<arch>/components/<name>.yml`):
- Single source of truth for packages, services, repos, kernel args, fragments
- `scripts/package_tracker.py` edits them safely (comments, order preserved)
- Example: `nvidia.yml` defines NVIDIA driver, CUDA, Container Toolkit

**Component Merging**:
- Selected components merged with frame (`frames/workstation.toml`)
- `packages`, `services`, `kernel_args` de-duplicated
- Supports multiple OpenSCAP profiles (CIS, PCI-DSS, HIPAA) via separate components

**Two Build Modes**:
- **Traditional**: ISO / qcow2 via `image-builder-cli`
- **Bootc**: Atomic container images using inverted Ansible pattern

### Inverted Ansible Pattern (bootc)

```
Traditional:           Inverted Pattern (this role):
┌──────────────────┐   ┌──────────────────┐
│  Deploy Image    │   │  Build Container │
└────────┬─────────┘   └────────┬─────────┘
         │                        │
         v                        v
┌──────────────────┐   ┌──────────────────┐
│ Run Ansible      │   │ Run Ansible      │
│ (post-deploy)    │   │ (build-time)     │
└────────┬─────────┘   └────────┬─────────┘
         │                        │
         v                        v
┌──────────────────┐   ┌──────────────────┐
│ Modify /etc/     │   │ Compile /usr/etc/│
│ (mutable)        │   │ (immutable)      │
└──────────────────┘   └────────┬─────────┘
                               │
                               v
                      ┌──────────────────┐
                      │  Ship Image      │
                      └────────┬─────────┘
                               │
                               v
                      ┌──────────────────┐
                      │ Runtime Merges   │
                      │ /usr/etc + /etc  │
                      └──────────────────┘
```

## Building Images

### Traditional Installer ISO

1. **Create/Edit Intent**
   ```bash
   cp profiles/examples/rocky-10-2-workstation-nvidia-components.yml profiles/studio.yml
   $EDITOR profiles/studio.yml                    # name, hostname, disk.size_gib, users, locale
   ```

2. **Build**
   ```bash
   just iso studio     # builds on tinybot → Output File: /var/tmp/osbuild-images/studio-<commit>.iso
   just fetch studio   # copies the ISO to ./dist/
   ```

3. **Installation**
   - Boots from ISO, asks only LUKS passphrase when `disk.encrypt: true`
   - Boots to `multi-user.target` (set by kickstart `%post`); each user signs in on tty1 with temporary password `syncopated`, chooses new one there
   - Two-stage firstboot: stage 1 (tty1 login) converges the system — update, toolchains, the default-armed `ansible-pull` — and ends by setting `graphical.target` as default and offering to switch to it (`systemctl isolate`); the machine pull marker `~/.initial-firstboot` (written by that pull) silences the hook
   - Stage 2 opens at the first graphical login via XDG autostart: the `yadm clone --bootstrap` offer, gated on the per-user `firstboot-stage2.done` marker
   - Root locked, `wheel` uses sudo

### Bootc Container Image

```bash
just bootc          # ansible-playbook playbooks/osbuild.yml --limit tinybot
```

### Other Images

```bash
# Rocky Linux 10.2 CUDA Application Container (podman load + tag on the builder)
just cuda-container

# VM disk image
just qcow2

# Fedora 44 Minimal Headless Vagrant Box
just vagrant
just vagrant-add    # fetch to ./dist/, then vagrant box add --name syncopated/fedora44-minimal
```

## Package Management

### Component Files Structure

Target directories (`roles/osbuild/files/<distro>/<major>/<arch>/components/`):
- `rocky/10/x86_64/` - Rocky Linux 10 workstation components
- `rocky/9/x86_64/` - Rocky Linux 9 workstation components
- `almalinux/10/x86_64/` - AlmaLinux 10 workstation components
- `almalinux/9/x86_64/` - AlmaLinux 9 NAS target components (base, anaconda, cockpit, nas-storage)
- `fedora/43/x86_64/` - Fedora 43 workstation components
- `fedora/44/x86_64/` - Fedora 44 workstation components

### Commands

**List components in target**
```bash
python3 scripts/package_tracker.py list --target rocky/10/x86_64
```

**Search packages across targets**
```bash
python3 scripts/package_tracker.py search nvidia
```

**Add packages to component**
```bash
python3 scripts/package_tracker.py add --target rocky/10/x86_64 base htop --verify
```

**Remove packages**
```bash
python3 scripts/package_tracker.py remove --target rocky/10/x86_64 base htop
```

**Verify against repos**
```bash
python3 scripts/package_tracker.py verify --target rocky/10/x86_64 base
```

**Playbook component selection**
```bash
python3 scripts/package_tracker.py playbook profiles/my-workstation.yml list
python3 scripts/package_tracker.py playbook profiles/my-workstation.yml add gui-toolkit --after fonts
```

**Interactive TUI**
```bash
python3 scripts/package_tracker.py tui
```

## Testing and Validation

**Test Suites**:
```bash
python3 -m pytest tests/                                    # pytest suite: intents, disk sizing, tailoring, parity, remote logging e2e, manifest, VM install
bats roles/osbuild/tests/                                 # role's BATS tests
```

### Validation Commands

**Disk sizing math**:
```bash
python3 -m pytest tests/test_disk_sizing.py tests/test_intent.py
```

**Rendered kickstarts**:
```bash
ksvalidator=$(which ksvalidator) && python3 -m pytest tests/test_disk_sizing.py tests/test_intent.py -k ksvalidator
```

**Firstboot injection**:
```bash
ansible-playbook roles/osbuild/tests/validate_firstboot_injection.yml
```

**Kickstart validation**:
```bash
bats roles/osbuild/tests/kickstart/
ansible-playbook roles/osbuild/tests/validate_kickstart_injection.yml -e ksvalidator=$(which ksvalidator)
```

**VM install test**:
```bash
SYNCOPATED_VM_ISO=<iso> python3 -m pytest tests/test_vm_install.py -s
```

### 48-Hour Burn-in Acceptance

```bash
sudo du -sh /var/log/audit                       # at or under 512 MB (CIS, PCI-DSS) / 2 GiB (HIPAA)
df -h /var/log/audit
sudo ls -l /var/log/audit                        # audit.log + at most num_logs - 1 rotated files
journalctl -b -0 --since -48h -t syncopated-audit
last -x shutdown reboot runlevel | head          # no unexpected halts or runlevel 1
uptime
sudo syncopated-scan                             # tailored report: deviations "not selected"
```

## Important Gotchas and Non-Obvious Patterns

### Component Management

**Component files are immutable sources**:
- Only `packages:` list changes via `scripts/package_tracker.py`
- Comments, key order, package order preserved byte-for-byte
- One component per concern: `nvidia.yml`, `intel-oneapi.yml`, `containers-virt.yml`

**Repository resolution**:
- `repo_urls` from selected components become `--extra-repo`
- Dropping a component drops its repositories (cascade effect)
- Component without `repo_urls` uses target base repos

### Build Process Nuances

**Intent vs Playbook variables**:
- Intents (`profiles/*.yml`) define user intent
- Playbooks (`playbooks/*.yml`) define build environment
- Build host computes variables intent never sets (extra repos, image type)

**Extra vars arrive as truthy strings**:
- `-e osbuild_only_generate=false` outranks the role's `set_fact` normalization (extra vars outrank `set_fact`)
- The role casts with `| bool` at each use site (`roles/osbuild/tasks/select_build_mode.yml`)

**Package pinning**:
- `osbuild_package_pins` restricts version with `{package: version}`
- Unpinned packages get `*` during build
- Only affects component blueprint composition

**Remote logging setup**:
- Controlled at playbook level, not intent level
- Requires both `osbuild_ansible_pull_repo` AND `osbuild_ansible_pull_args` to be set
- Kickstart injection happens only when both variables are non-empty

**Build progress watching**:
- In-play builds run asynchronously; the play waits via `ansible.builtin.async_status` (`roles/osbuild/tasks/build.yml`) and prints no live progress
- Operators watch live progress in another terminal with `just watch`
- `osbuild_progress_interval` (30 s) sets the async retry delay (clamped ≥ 1 s, ≤ timeout); `osbuild_build_timeout` (14400 s) sets the job window and retry count
- The build resets the umask to `0022` (template + `osbuild_image_build` module) so installer rootfs files stay world-readable on hardened (CIS `027`) build hosts

### Architecture Patterns

**Role Inversion (bootc)**:
- Ansible runs INSIDE Containerfile during image build
- Configurations target `/usr/etc` (vendor, immutable) not `/etc` (runtime)
- Atomic updates via `bootc switch`, no configuration drift

**Component-to-Playbook Selection**:
- Components (`.yml` files) define package content
- Playbooks (`.yml` files) select which components to build from
- Intents merge components with frame + kickstart

### Tool Interaction

**Package tracker output**:
- `list` shows `[x]` for selected components in playbooks
- `add` refuses names that have no component file for the target
- `remove` refuses to empty a component (minimum one package required)

**Repository verification**:
- `verify` command checks package availability against target's repos
- Uses `dnf repoquery --repofrompath` with prefix-based repo IDs
- Comps groups (`@name`) marked as `skipped: comps group`

## Project Structure Summary

### Directory Tree

```
osbuild/
├── lib/osbuild_progress_viewer/           # Ruby TUI progress viewer
│   ├── cli.rb, model.rb, panel.rb, etc.
│   └── spec/                              # RSpec tests
├── gems/osbuild_progress/                  # Ruby gem CLI tools
│   └── lib/osbuild_progress/              # Progress parsing library
├── roles/osbuild/                         # Main Ansible role
│   ├── library/                          # Ansible modules
│   ├── files/                           # Component files & blueprints
│   ├── tasks/                           # Role tasks
│   ├── vars/                            # Distribution-specific vars
│   └── tests/                           # Role validation tests
├── playbooks/                            # Ansible playbooks
│   ├── build.yml                         # Intent-based ISO builder
│   ├── osbuild.yml                        # Bootc/VML image builder
│   └── osbuild-*.yml                      # Specialized builders
├── scripts/                              # Python tools
│   └── package_tracker.py                # Component package manager
├── spec/                                # RSpec for Ruby gems
├── features/                            # Cucumber BDD features
├── tests/                               # Python pytest suite
├── profiles/                            # Intent examples
│   ├── examples/                        # Committed examples
│   └── *.yml                            # User intents (gitignored)
├── schema/                              # Intent validation
│   └── intent.schema.json               # JSON schema
├── requirements.txt                      # Python dependencies
└── requirements.yml                      # Ansible collections
```

### Key Files

**Critical for Agents**:
- `scripts/package_tracker.py` - Package management CLI
- `playbooks/build.yml` - ISO build orchestrator
- `roles/osbuild/README.md` - Role documentation
- `schema/intent.schema.json` - Intent validation

**Component Files Examples**:
- `roles/osbuild/files/fedora/44/x86_64/components/nvidia.yml`
- `roles/osbuild/files/rocky/10/x86_64/components/intel-oneapi.yml`
- `roles/osbuild/files/almalinux/10/x86_64/components/base.yml`
- `roles/osbuild/files/almalinux/9/x86_64/components/nas-storage.yml`

## Debugging Common Issues

### Build Failures

**Dependency Errors**:
```bash
# Verify repository URLs are accessible
curl -I <repo-url>
# Check component repo_urls in target component files
python3 scripts/package_tracker.py list --target rocky/10/x86_64
```

**Package Not Found**:
```bash
# Check package name spelling
python3 scripts/package_tracker.py search <partial-name>
# Verify package exists in target repos
# Look at component files: roles/osbuild/files/<distro>/<major>/<arch>/components/
```

**Disk Sizing Issues**:
```bash
python3 -m pytest tests/test_disk_sizing.py --tb=short
```

### Runtime Issues

**Firstboot Splash**:
```bash
# Check for missing tools
ls -la /usr/local/bin/syncopated-*
# Check the tty1 trigger hook and boot target (multi-user.target until firstboot ends)
cat /etc/profile.d/syncopated-firstboot.sh; systemctl get-default
# Test firstboot script
files/firstboot/syncopated-firstboot
```

**Package Tracker**:
```bash
# Ensure Python dependencies
pip install -r requirements.txt
# Check for questionary/rich
python3 -c "import questionary, rich; print('OK')"
```

## Next Steps for New Agents

1. **Practice with Example** from README: "A new workstation ISO"
2. **Test with Python**: `python3 scripts/package_tracker.py tui --help`
3. **Validate Intent**: `python3 -c "import jsonschema, yaml; print('schema OK')"` if modules exist
4. **Understand Component File Structure**: Explore `roles/osbuild/files/rocky/10/x86_64/components/`
5. **Learn Build Process**: Run a simple example and trace through the playbooks

## Architecture Decision Records

See the complete goal package at `goals/standalone-workstation-hardening/goal.md` for detailed specifications and acceptance criteria.

---

*This AGENTS.md is generated from the repository analysis and should be updated when the codebase changes significantly.*
