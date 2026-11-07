This page provides a high-level introduction to **OSBuild Image Builder**, a repository for composing custom workstation images — unattended installer ISOs, bootc containers, application containers, and Vagrant boxes — for **Fedora, AlmaLinux, and Rocky Linux**. It is **Layer 0** of the three-repository [Syncopated stack](README.md#the-three-repositories), responsible for embedding correctness into the machine *before* it exists. After installation, Layer 1 (`workstation`) converges the machine into correctness via `ansible-pull`, and Layer 2 (dotfiles/yadm) manages the user environment.

## What OSBuild Image Builder Is

OSBuild Image Builder is an **Ansible-based build system** that transforms a **validated intent** into a **bootable, unattended installer ISO** or other image formats (bootc containers, QCOW2 VM disks, Vagrant boxes). It leverages **Red Hat's `image-builder` and `osbuild`** tools to compose images from **component-based blueprints**, ensuring reproducibility, auditability, and compliance with hardening standards like **CIS, PCI-DSS, and HIPAA**.

### Core Principles
- **Intent-Driven**: Every build starts with a **validated intent** (YAML file) that declares the workstation's configuration (distro, components, hardening, disk, users, locale, remote logging).
- **Component-Based**: Packages, services, and configurations are organized into **components** (YAML files), which are merged into a **blueprint** for `image-builder`.
- **Schema-Validated**: Intents are validated against [`schema/intent.schema.json`](schema/intent.schema.json) before any build task executes.
- **Hardening by Default**: OpenSCAP profiles (CIS, PCI-DSS, HIPAA) are applied at build time, tailored for standalone workstations with no central log collector.
- **Unattended Installation**: ISOs install without user interaction (except for LUKS passphrase if disk encryption is enabled).
- **Firstboot Integration**: A two-stage first-login splash (`syncopated-firstboot`) ensures the machine converges via `ansible-pull` (Layer 1) and offers yadm dotfiles bootstrap (Layer 2).

Sources: [README.md](README.md#L1-L50)

---

## Architecture Overview

The OSBuild Image Builder repository is structured as a **three-layer stack**, where each layer builds upon the previous one:

1. **Base Image (Layer 0 - This Repository)**: Composes the machine image from an intent.
2. **Host (Layer 1 - [`workstation`](https://gitlab.com/syncopatedX/workstation))**: Converges the installed system via `ansible-pull`.
3. **User (Layer 2 - dotfiles/yadm)**: Manages the user environment via `yadm clone` and `yadm bootstrap`.

### High-Level Workflow
The following **Mermaid diagram** illustrates the workflow from intent to bootable image:

```mermaid
flowchart TD
    A[Intent YAML\nprofiles/<name>.yml] -->|Validates Against| B[schema/intent.schema.json]
    B -->|If Valid| C[Universal Build Playbook\nplaybooks/build.yml]
    C -->|Generates| D[Deterministic Kickstart\n+ Hardened Blueprint]
    D -->|image-builder compose| E[Personalized Unattended ISO\n<name>-<commit>.iso]
    E -->|Install| F[First Boot\nStage 1: ansible-pull\nStage 2: yadm bootstrap]
    F -->|Converges to| G[Layer 1: workstation\nLayer 2: dotfiles]
```

### Key Directories and Files
| **Path** | **Purpose** |
|----------|-------------|
| [`playbooks/build.yml`](playbooks/build.yml) | Universal playbook for generating installer ISOs from intents. |
| [`playbooks/osbuild.yml`](playbooks/osbuild.yml) | Playbook for building bootc container images or VM disk images. |
| [`roles/osbuild/`](roles/osbuild/) | Primary Ansible role: intent engine, kickstart, hardening, firstboot, progress. |
| [`profiles/`](profiles/) | User intents (gitignored, except whitelisted examples). |
| [`profiles/examples/`](profiles/examples/) | 13 committed example intents, one per ISO variant. |
| [`schema/intent.schema.json`](schema/intent.schema.json) | JSON Schema for validating intents. |
| [`Justfile`](Justfile) | Single-command interface for builds, tests, and package tracking. |
| [`scripts/package_tracker.py`](scripts/package_tracker.py) | CLI and TUI for managing component packages. |
| [`lib/osbuild_progress_viewer/`](lib/osbuild_progress_viewer/) | Ruby TUI for live build progress monitoring. |

Sources: [README.md](README.md#L50-L100)

---

## Key Concepts

### 1. Intent
An **intent** is a YAML file in [`profiles/`](profiles/) that describes a single workstation. It includes:
- **Distro** (e.g., `rocky-10.2`, `fedora-44`).
- **Components** (e.g., `base`, `gnome-desktop`, `nvidia`).
- **Hardening Profile** (e.g., `cis-l2-workstation`, `pci-dss`, `hipaa`).
- **Disk Configuration** (size, encryption, layout).
- **Users** (names, groups, SSH keys).
- **Locale** (language, keyboard, timezone).
- **Remote Logging** (mTLS journal shipping via `systemd-journal-upload`).

Example intent:
```yaml
intent:
  name: studio
  distro: rocky-10.2
  arch: x86_64
  hostname: studio
  components: [base, gnome-desktop, nvidia]
  hardening: cis-l2-workstation
  disk:
    size_gib: 512
    encrypt: true
  users:
    - name: alice
      gecos: Alice Developer
      groups: [wheel, docker]
  locale:
    language: en_US.UTF-8
    keyboard: us
    timezone: America/New_York
```

Sources: [schema/intent.schema.json](schema/intent.schema.json#L1-L50)

---

### 2. Component
A **component** is a YAML file in [`roles/osbuild/files/<distro>/<major>/<arch>/components/<name>.yml`](roles/osbuild/files/) that defines a **single concern** (e.g., `nvidia`, `cockpit`, `development`). Components include:
- **Packages**: List of RPM packages to install.
- **Services**: Systemd services to enable.
- **Kernel Arguments**: Kernel command-line parameters.
- **Repositories**: Extra `repo_urls` for the component.
- **Fragments**: Kickstart snippets or configuration files.

**Rule**: Only [`scripts/package_tracker.py`](scripts/package_tracker.py) may edit the `packages:` list in a component file. This ensures **byte-for-byte reproducibility** and **auditability**.

Sources: [README.md](README.md#L100-L150)

---

### 3. Blueprint
A **blueprint** is a TOML file that `image-builder` consumes to compose an image. It is generated by merging:
- A **frame** (static TOML, e.g., [`roles/osbuild/files/fedora/44/x86_64/frames/workstation.toml`](roles/osbuild/files/fedora/44/x86_64/frames/)).
- **Selected components** (from the intent's `components` list).
- **Hardening profile** (OpenSCAP tailoring, e.g., CIS L2 Workstation).

The blueprint includes:
- **Packages** (from components).
- **Kickstart** (for installer ISOs).
- **Disk layout** (computed from `disk.size_gib`).
- **Users** (with hashed passwords).
- **OpenSCAP tailoring** (for hardening).

Sources: [README.md](README.md#L200-L250)

---

### 4. Hardening Profiles
OSBuild Image Builder supports **OpenSCAP hardening profiles** tailored for standalone workstations:
| **Profile** | **Audit Log Size** | **Rotation Cap** | **Unselected Rules** | **Default Password Length** |
|-------------|-------------------|------------------|----------------------|-----------------------------|
| `cis-l2-workstation` | 4 GiB | 32 MB × 16 | `dac_modification_*`, `file_deletion_events_*`, `unsuccessful_file_modification_*` | 14 characters |
| `pci-dss` | 4 GiB | 32 MB × 16 | `dac_modification_*`, `file_deletion_events_*` | 12 characters |
| `hipaa` | 10 GiB | 64 MB × 32 | None | Not enforced |

**Key Features**:
- **Non-halting disk full actions**: Auditd rotates logs within the cap and never halts the system.
- **Desktop noise suppression**: Unselects rules that fire on desktop file operations (e.g., saving files, renaming).
- **Tailored scans**: `syncopated-scan` generates HTML and ARF reports comparing the host against the stock and tailored profiles.

Sources: [README.md](README.md#L250-L300)

---
### 5. Disk Layout
Volume sizes are **computed at build time** from `disk.size_gib` (declared in GiB, where 1 GiB = 1024³ bytes). The layout depends on the hardening profile:
| **Condition** | **Result** |
|---------------|------------|
| Disk smaller than declared size | Install aborts with both sizes on screen. |
| Disk larger than declared | Surplus goes to `/home`. |
| `disk.encrypt: true` | LUKS encryption on the physical volume. |
| `hardening: none` | Simple layout: `/`, `/usr`, `/var`, `/home`. |
| Any hardening profile | Compliant layout: `/var/tmp`, `/var/log`, `/var/log/audit` (4 GiB for CIS/PCI-DSS, 10 GiB for HIPAA). |
| `nvidia` or `cuda-container` component | `/usr` raised to 80 GiB. |

**Firstboot Disk Check**:
- Below 25% free on `/var/log/audit`, `syncopated-audit-warn` logs a warning to the journal, writes a motd/Cockpit banner, and shows `wheel` users a GNOME notification.

Sources: [README.md](README.md#L300-L350)

---
### 6. Firstboot Splash
The **two-stage first-login splash** (`syncopated-firstboot`) ensures seamless handoff to Layer 1 (`workstation`):
1. **Stage 1 (TTY1 Console)**:
   - Waits for network.
   - Updates the system.
   - Runs `sudo ansible-pull` (if `/etc/syncopated-ansible-pull.conf` exists).
   - Verifies the pull marker (`~/.initial-firstboot`).
   - Sets `graphical.target` as default and offers a reboot.

2. **Stage 2 (Graphical Login)**:
   - Offers to auto-run `yadm clone --bootstrap` (or print commands/skip).

**Arming the Pull**:
- The playbook writes `/etc/syncopated-ansible-pull.conf` if both `osbuild_ansible_pull_repo` and `osbuild_ansible_pull_args` are non-empty (default: armed for every firstboot-enabled ISO).

Sources: [README.md](README.md#L150-L200)

---
## Supported Image Types
OSBuild Image Builder supports multiple image formats, each with a dedicated `just` recipe:

| **Image Type** | **Command** | **Description** | **Playbook** |
|----------------|-------------|-----------------|--------------|
| **Installer ISO** | `just iso <intent>` | Unattended installer ISO from an intent. | [`playbooks/build.yml`](playbooks/build.yml) |
| **bootc Container** | `just bootc` | Host-native bootc container image. | [`playbooks/osbuild.yml`](playbooks/osbuild.yml) |
| **QCOW2 VM Disk** | `just qcow2` | VM disk image (QCOW2 format). | [`playbooks/osbuild.yml`](playbooks/osbuild.yml) |
| **CUDA Container** | `just cuda-container` | Rocky Linux 10.2 CUDA application container. | [`playbooks/osbuild-rocky-cuda-container.yml`](playbooks/osbuild-rocky-cuda-container.yml) |
| **Vagrant Box** | `just vagrant` | Fedora 44 minimal headless Vagrant box (Libvirt). | [`playbooks/osbuild-fedora44-vagrant.yml`](playbooks/osbuild-fedora44-vagrant.yml) |

**Build Host**:
- All builds run on a **builder host** (default: `tinybot`; `gir` is commented out in [`inventory/hosts.yml`](inventory/hosts.yml)).
- The builder must run **Fedora or EL 10** (AlmaLinux/Rocky 10) with `image-builder` installed.

Sources: [Justfile](Justfile#L1-L50), [README.md](README.md#L400-L450)

---
## Build Progress Monitoring
OSBuild Image Builder provides **real-time progress monitoring** for builds via:
1. **Progress JSONL Format**:
   - Every build writes JSON Lines to `{{ osbuild_log_dir }}/{{ osbuild_blueprint_name }}-<epoch>.progress.jsonl`.
   - Fields: `ts` (timestamp), `event` (`phase`, `stage`, `log`, `result`), `phase`, `pipeline`, `stage`, `step`, `total`, `elapsed_s`, `message`.
   - The last line is a `"result"` record with `status` (`FINISHED`/`FAILED`), `image_path`, and `exit_code`.

2. **Live TUI Viewer**:
   - Run `just watch` in a separate terminal to monitor builds in real-time.
   - Uses [`bin/osbuild-progress`](bin/osbuild-progress) (Ruby TUI) to poll `current.progress.jsonl` on the builder.

3. **CLI Parser**:
   - [`osbuild-progress-parse`](gems/osbuild_progress/) (from the `osbuild_progress` gem) parses `image-builder build` output into JSON Lines.

**Example**:
```bash
# Watch a build live
just watch

# Parse build output manually
image-builder build ... | osbuild-progress-parse --file build.progress.jsonl
```

Sources: [README.md](README.md#L450-L550)

---
## Project Structure
The repository is organized as follows:

```mermaid
graph TD
    A[/] --> B[playbooks/]
    A --> C[roles/]
    A --> D[profiles/]
    A --> E[schema/]
    A --> F[scripts/]
    A --> G[Justfile]
    A --> H[README.md]

    B --> B1[build.yml]
    B --> B2[osbuild.yml]
    B --> B3[osbuild-fedora44-*.yml]
    B --> B4[osbuild-rocky-*.yml]

    C --> C1[osbuild/]
    C1 --> C1a[tasks/]
    C1 --> C1b[templates/]
    C1 --> C1c[files/]
    C1 --> C1d[library/]
    C1 --> C1e[filter_plugins/]

    D --> D1[examples/]
    D --> D2[*.yml]

    E --> E1[intent.schema.json]

    F --> F1[package_tracker.py]
```

**Key Files**:
- [`osbuild.yml`](osbuild.yml): Thin wrapper for `playbooks/osbuild.yml`.
- [`playbooks/build.yml`](playbooks/build.yml): Universal playbook for intent-driven ISO builds.
- [`roles/osbuild/`](roles/osbuild/): Primary role for image building, hardening, and firstboot.
- [`schema/intent.schema.json`](schema/intent.schema.json): Intent validation schema.
- [`Justfile`](Justfile): Single-command interface for all operations.

Sources: [README.md](README.md#L1-L100)

---
## Getting Started
For **beginner developers**, follow this logical progression:

1. **Start Here**: Read [`docs/just-for-dummies.md`](docs/just-for-dummies.md) for a **zero-theory quick start** with `just` recipes.
2. **Understand the System**: Continue with this page to grasp the **architecture and concepts**.
3. **Dive Deeper**: Explore the **reference documentation** in [`roles/osbuild/README.md`](roles/osbuild/README.md) for variables, tasks, and advanced configurations.

**Next Steps**:
- [Quick Start Guide for Building ISOs](2-quick-start-guide-for-building-isos)
- [Essential Justfile Recipes](3-essential-justfile-recipes)
- [Validating Intents Against Schema](5-validating-intents-against-schema)

---
## Supported Distributions and Targets
OSBuild Image Builder supports the following **distributions** and **targets**:

| **Distribution** | **Major Version** | **Point Release** | **Architecture** | **Components** | **Frames** |
|------------------|-------------------|-------------------|------------------|----------------|------------|
| Fedora | 43 | 43 | x86_64 | 16 | 1 |
| Fedora | 44 | 44 | x86_64 | 21 | 3 |
| AlmaLinux | 9 | 9.8 | x86_64 | 4 | 1 |
| AlmaLinux | 10 | 10.2 | x86_64 | 23 | 1 |
| Rocky Linux | 9 | 9.8 | x86_64 | 14 | 1 |
| Rocky Linux | 10 | 10.2 | x86_64 | 26 | 2 |

**Target Paths**:
- Components: [`roles/osbuild/files/<distro>/<major>/<arch>/components/`](roles/osbuild/files/)
- Frames: [`roles/osbuild/files/<distro>/<major>/<arch>/frames/`](roles/osbuild/files/)

Sources: [README.md](README.md#L550-L600)

---
## Testing and Validation
OSBuild Image Builder includes **comprehensive testing** to ensure correctness:
| **Suite** | **Command** | **Covers** |
|-----------|-------------|------------|
| **pytest** | `just test-py` | Intents, disk sizing, OpenSCAP tailoring, component parity, package tracker, remote logging, manifest, VM install. |
| **BATS** | `just test-bats` | Firstboot injection, kickstart injection, hardening, preflight. |
| **Role Validation** | `just test-role` | Build modes, firstboot injection, hardening, kickstart injection, repo preflight. |
| **Cucumber** | `just test-features` | Misuse boundaries, module contract, parser CLI, progress file/parser, provisioning, quality gates, README schema. |
| **RSpec** | `just test-ruby` | `osbuild_image_build` module, progress gem, viewer. |

**Run All Tests**:
```bash
just test    # Runs all test suites
just lint    # Runs ansible-lint, rubocop, shellcheck, and intent validation
```

Sources: [README.md](README.md#L650-L700), [Justfile](Justfile#L200-L250)

---
## Summary
OSBuild Image Builder is a **powerful, intent-driven system** for composing custom workstation images with:
- **Reproducibility**: Component-based blueprints and schema-validated intents.
- **Hardening**: OpenSCAP profiles tailored for standalone workstations.
- **Automation**: Unattended installation and firstboot convergence.
- **Flexibility**: Support for multiple image types (ISOs, bootc, QCOW2, Vagrant).
- **Monitoring**: Real-time progress tracking via TUI and JSONL logs.

**For Beginner Developers**:
Start with [`docs/just-for-dummies.md`](docs/just-for-dummies.md) to learn the basics, then explore this page and the [Quick Start Guide for Building ISOs](2-quick-start-guide-for-building-isos) to begin building your own images.