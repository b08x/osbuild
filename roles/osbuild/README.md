# OSBuild - Custom Workstation Image Builder

An Ansible role for building custom workstation images with
`image-builder-cli` — Fedora 43/44, AlmaLinux 9/10, and Rocky 9/10 — including
images with GNOME 49 and Sway, NVIDIA drivers, CUDA, Intel oneAPI, and
container tooling. It is the machinery behind the `just` recipes of the root
`Justfile`.

This file is Part 2 of the manual, the reference layer: complete variables,
kickstart, firstboot, OpenSCAP tailoring, bootc, and blueprint composition.
What to type lives in [`docs/just-for-dummies.md`](../../docs/just-for-dummies.md);
what it means and why lives in the [root README](../../README.md), whose
[This Manual](../../README.md#this-manual) section defines the vocabulary
(intent, component, frame, target, blueprint, profile). AI coding agents
start at the root README's
[For Coding Agents](../../README.md#for-coding-agents).

## Table of Contents

- [Overview](#overview)
- [Architecture](#architecture)
  - [Ansible Role Inversion Pattern](#ansible-role-inversion-pattern)
  - [Build Modes: Traditional vs Bootc](#build-modes-traditional-vs-bootc)
- [Features](#features)
- [Requirements](#requirements)
  - [Build Host](#build-host)
  - [Ansible](#ansible)
- [Installation](#installation)
- [Usage Examples](#usage-examples)
  - [NVIDIA Workstation](#nvidia-workstation)
  - [Hardened Workstation with Remote Logging](#hardened-workstation-with-remote-logging)
  - [Intel oneAPI in Image (Large ISO)](#intel-oneapi-in-image-large-iso)
  - [Custom Disk Layout](#custom-disk-layout)
  - [Components Blueprint (non-installer images)](#components-blueprint-non-installer-images)
  - [Fedora 44 Minimal Headless Vagrant Box (Libvirt)](#fedora-44-minimal-headless-vagrant-box-libvirt)
  - [Using Static Blueprint](#using-static-blueprint)
  - [Custom Package List](#custom-package-list)
- [Role Variables](#role-variables)
  - [What to build](#what-to-build)
  - [Build mode](#build-mode)
  - [Blueprint](#blueprint)
  - [Installer](#installer)
  - [Build host variables](#build-host-variables)
  - [bootc only](#bootc-only)
- [Build Mechanics](#build-mechanics)
  - [Composing a Blueprint from Components](#composing-a-blueprint-from-components)
  - [OpenSCAP Profiles](#openscap-profiles)
  - [Repositories](#repositories)
  - [Installer Kickstart](#installer-kickstart)
    - [Layout](#layout)
    - [Compliant layout](#compliant-layout)
    - [When a volume fills up](#when-a-volume-fills-up)
  - [First-Login Splash (yadm dotfiles)](#first-login-splash-yadm-dotfiles)
  - [Firstboot Environment Scripts](#firstboot-environment-scripts)
  - [Flathub Remote](#flathub-remote)
- [Static Blueprints](#static-blueprints)
  - [NVIDIA CDI automation](#nvidia-cdi-automation)
- [bootc Container Images](#bootc-container-images)
- [Blueprint Customization](#blueprint-customization)
- [Advanced Configuration](#advanced-configuration)
- [Testing & Validation](#testing--validation)
- [Troubleshooting](#troubleshooting)
- [Secure Boot Considerations](#secure-boot-considerations)
- [License](#license)
- [References](#references)
- [Contributing](#contributing)

## Overview

This role automates the complete workflow for building custom workstation images:

1. **Infrastructure Setup**: Installs and configures image-builder-cli on the build host
2. **Repository Configuration**: Loads third-party repository sources (RPM Fusion, EPEL, NVIDIA, Intel oneAPI)
3. **Blueprint Management**: Creates and validates blueprint definitions
4. **Build Execution**: Compiles the ISO image asynchronously and waits for the job with `ansible.builtin.async_status` (`tasks/build.yml`); the play prints no live progress, so monitor it in another terminal with `just watch`, and the failure report records the build's exit code, duration and progress file
5. **Image Delivery**: Downloads the final ISO to a specified output directory

The role supports both **static blueprints** (TOML files) and **dynamic templating** (Jinja2).

## Architecture

### Ansible Role Inversion Pattern

This role implements the **Ansible Role Inversion** pattern for bootc-based images:

```shell
Traditional Pattern:              Inverted Pattern (this role):
┌──────────────────┐             ┌──────────────────┐
│  Deploy Image    │             │  Build Container │
└────────┬─────────┘             └────────┬─────────┘
         │                                │
         v                                v
┌──────────────────┐             ┌──────────────────┐
│ Run Ansible      │             │ Run Ansible      │
│ (post-deploy)    │             │ (build-time)     │
└────────┬─────────┘             └────────┬─────────┘
         │                                │
         v                                v
┌──────────────────┐             ┌──────────────────┐
│ Modify /etc/     │             │ Compile /usr/etc/│
│ (mutable)        │             │ (immutable)      │
└──────────────────┘             └────────┬─────────┘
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

Read the two columns as a figure/ground flip: traditional Ansible treats
configuration as the figure, applied to a finished image after the fact; here
the image is the figure and configuration its ground, compiled into it at
build time. At the runtime merge the two `/etc` trees swap foreground and
background — vendor defaults underneath, local overrides on top.

**Key Principles:**

1. **Build-time Compilation**: Ansible runs INSIDE the Containerfile during image build, not post-deployment
2. **Immutable Vendor Defaults**: Configurations target `/usr/etc` (vendor layer) instead of `/etc` (local overrides)
3. **Separation of Concerns**: Build-time defaults vs runtime overrides
4. **Atomic Updates**: Configuration changes require rebuilding the image (bootc switch)

**Directory Structure:**

- `/usr/etc/` — Vendor defaults (immutable, part of image)
- `/usr/lib/systemd/system/` — Vendor systemd units
- `/usr/etc/kernel/cmdline.d/` — Kernel parameter snippets
- `/etc/` — Local runtime overrides (mutable, persists across upgrades)

**What the inversion buys:**

- Immutable infrastructure: configs are baked into the image
- Declarative: the image IS the desired state
- Testable: validate configurations in CI before deployment
- Atomic upgrades: `bootc switch` brings new configs atomically
- No configuration drift: runtime state cannot diverge from the image

### Build Modes: Traditional vs Bootc

This role supports two build modes. The table below is for choosing between
them; what each mode produces is compared in
[bootc vs Traditional ISO](#bootc-vs-traditional-iso).

| Aspect | Traditional (image-builder-cli) | Bootc (Container-based) |
| -------- | ------------------------------- | ------------------------- |
| Output | ISO / qcow2 / ami | OCI container image + bootable disk |
| Updates | DNF package updates | Atomic container updates (bootc switch) |
| Config | /etc (mutable) | /usr/etc (vendor) + /etc (overrides) |
| Ansible | Post-deployment | Build-time (inverted pattern) |
| Use Case | Traditional installations | Immutable infrastructure, GitOps |

**When to use bootc:**

- You want atomic, image-based OS updates
- You're implementing GitOps workflows
- You need guaranteed configuration consistency
- You want to test the exact runtime state in CI

**When to use traditional:**

- You need a bootable ISO for bare-metal installation
- You prefer traditional package-based updates
- You need maximum runtime flexibility

## Features

- **Dual desktop environments**: GNOME 49 with the Sway window manager
- **NVIDIA support**: proprietary drivers, CUDA toolkit, Container Device Interface (CDI)
- **Intel oneAPI**: configurable image-time or first-boot installation
- **Container tooling**: Podman, Docker CE, GPU-accelerated containers
- **Development tools**: GCC, Python, Node.js, rbenv + ruby-build, Rust, C build headers, Ansible collections
- **Virtualization**: libvirt, QEMU/KVM, Vagrant
- **First-boot automation**: an embedded two-stage first-login script (`files/firstboot/syncopated-firstboot`) runs stage 1 system convergence (update, toolchains, the default-armed `ansible-pull`) and a stage 2 yadm dotfiles offer
- **Error handling**: detailed logging, retry logic, and diagnostics on failure

## Requirements

### Build Host

- **Operating System**: a Fedora (or EL 10) build host. This repository's active builder is the inventory host
`tinybot` (`inventory/hosts.yml`, the `builder` group; `gir` is present but
commented out); `just check-host` verifies ssh, passwordless sudo and `image-builder` on whichever builder the play targets
- **Disk Space**: Minimum 50GB free in build directory
  - Add ~30GB more if `osbuild_blueprint_components` includes `intel-oneapi`
- **Memory**: 4GB RAM minimum, 8GB recommended
- **Network**: Internet connectivity for repository access
- **Privileges**: Sudo access for package installation and service management

### Ansible

- **Ansible Version**: ansible-core 2.15 or higher (tested with 2.21)
- **Python**: Python 3.11+ on the controller, with `jsonschema` and `passlib` (`dnf install python3-jsonschema python3-passlib`, or `pip install -r requirements.txt`)
- **Collections**: `ansible.utils` (`ansible-galaxy collection install -r requirements.yml`), `ansible.posix`, `community.general`, `containers.podman` (>=1.10.0; the bootc path calls `containers.podman.podman_image`)

## Installation

The role is not published to Ansible Galaxy; no Galaxy package exists. It
lives at `roles/osbuild/` in this repository and is consumed in place by the
playbooks:

- `playbooks/build.yml` — the intent-based ISO builder: it validates
  `profiles/<name>.yml` against `schema/intent.schema.json` and maps the
  intent onto this role's variables
- `playbooks/osbuild.yml` — the bootc and VM image builder

To use the role from another project, clone this repository and point your
playbook at its `roles/osbuild/` (via `ansible.cfg`'s `roles_path` or a
symlink); the [Usage Examples](#usage-examples) below show the variable
patterns either way.

## Usage Examples

Installer ISOs are built from intents (`profiles/examples/`, `schema/intent.schema.json`):

```bash
ansible-playbook playbooks/build.yml -e @profiles/examples/rocky-10-2-workstation-nvidia-components.yml
```

### NVIDIA Workstation

```yaml
# profiles/gx.yml
intent:
  name: gx-workstation
  distro: rocky-10.2
  arch: x86_64
  hostname: gx
  components: [base, anaconda, gnome-desktop, fonts, audio, development, containers-virt, nvidia]
  hardening: none
  disk: {size_gib: 931}
  users: [{name: ada, gecos: "Ada Lovelace"}]
  locale: {language: en_US.UTF-8, keyboard: us, timezone: Europe/London}
```

### Hardened Workstation with Remote Logging

```yaml
intent:
  name: studio-cis
  distro: rocky-10.2
  arch: x86_64
  hostname: studio
  components: [base, anaconda, gnome-desktop, fonts, audio, development, cockpit]
  hardening: cis-l2-workstation
  disk: {size_gib: 476, tmp: lv, serial: S5GXNF0R123}
  users: [{name: ada, gecos: "Ada Lovelace", ssh_pubkey: "ssh-ed25519 AAAA... ada@laptop"}]
  locale: {language: en_US.UTF-8, keyboard: us, timezone: America/New_York}
  remote_logging:
    enabled: true
    url: https://logs.lan:19532
    ca_cert: /home/ada/pki/ca.pem
    client_cert: /home/ada/pki/studio.pem
    client_key: /home/ada/pki/studio.key
```

### Intel oneAPI in Image (Large ISO)

```yaml
intent:
  name: hpc-workstation
  distro: rocky-10.2
  arch: x86_64
  hostname: hpc
  components: [base, anaconda, gnome-desktop, development, intel-graphics, intel-oneapi]
  hardening: none
  disk: {size_gib: 1863}
  users: [{name: ada, gecos: "Ada Lovelace"}]   # joins render and video (intel-oneapi user_groups)
  locale: {language: en_US.UTF-8, keyboard: us, timezone: America/New_York}
```

Large builds take time: `-e osbuild_only_generate=false -e osbuild_build_timeout=21600` builds inside the play with a 6-hour limit.

### Custom Disk Layout

The sizing variables are role defaults; override them in `group_vars`/`host_vars` of the build host (an intent cannot set them):

```yaml
# inventory/group_vars/builder.yml
osbuild_kickstart_usr_max_gib: 128
osbuild_kickstart_var_max_gib: 512    # VM images and containers
osbuild_kickstart_var_weight: 6       # /var grows twice as fast as /usr
osbuild_kickstart_home_min_gib: 50
```

### Components Blueprint (non-installer images)

```yaml
- hosts: builder
  roles:
    - role: osbuild
      vars:
        osbuild_distro: rocky-10.2
        osbuild_image_type: qcow2
        osbuild_kickstart_enabled: false
        osbuild_blueprint_components: [base, gnome-desktop, fonts, development]
```

### Fedora 44 Minimal Headless Vagrant Box (Libvirt)

```yaml
- hosts: builder
  roles:
    - role: osbuild
      vars:
        osbuild_distro: fedora-44
        osbuild_arch: x86_64
        osbuild_image_type: generic-vagrant-libvirt
        osbuild_blueprint_name: fedora-44-vagrant-minimal
        osbuild_blueprint_description: "Fedora 44 Minimal Headless Vagrant Box"
        osbuild_blueprint_components:
          - base
        osbuild_blueprint_frame_path: "fedora/44/x86_64/frames/vagrant.toml"
        osbuild_output_filename: "fedora-44-vagrant-minimal.box"
        osbuild_kickstart_enabled: false
        osbuild_kickstart_sudoers: false
        osbuild_firstboot_enabled: false
        osbuild_flathub_enabled: false
        osbuild_sources: []
```

### Using Static Blueprint

The repository ships no static blueprints; this mechanism consumes a
blueprint you author yourself, placed under the role's `files/` (the path is
relative to it):

```yaml
- hosts: builder
  roles:
    - role: osbuild
      vars:
        osbuild_static_blueprint_path: "fedora/43/x86_64/my-custom.toml"   # your own file
```

### Custom Package List

```yaml
- hosts: builder
  roles:
    - role: osbuild
      vars:
        osbuild_extra_packages:
          - vim-enhanced
          - tmux
          - neovim
          - ripgrep
          - fd-find
```

## Role Variables

All defaults live in `defaults/main.yml`. A typical playbook sets only the variables in [What to build](#what-to-build) plus a few switches; everything else has a working default. Names that start with `_` (`_osbuild_distro_version`, `_nvidia_sources`, …) are internal helpers derived from other variables: do not set them.

Which groups apply depends on what you build:

| Building | Groups that apply |
|---|---|
| ISO installer (`image-installer`, `minimal-installer`) | What to build, Build mode, Blueprint, Repositories, Installer, Build host |
| VM or container image (`qcow2`, `container`, …) | What to build, Build mode, Blueprint, Repositories, Build host. Set `osbuild_kickstart_enabled`, `osbuild_kickstart_sudoers` and `osbuild_firstboot_enabled` to `false`: image-builder rejects installer settings for these types. Containers also set `osbuild_flathub_enabled: false` |
| bootc image (`osbuild_build_bootc: true`) | What to build, bootc |

### What to build

| Variable | Default | Description |
|---|---|---|
| `osbuild_distro` | `fedora-43` | Target distribution as `image-builder list` names it (`rocky-10.2`, not `rocky-10`) |
| `osbuild_arch` | `x86_64` | Target architecture |
| `osbuild_image_type` | `minimal-installer` on a Fedora build host, else `image-installer` | image-builder image type (`image-installer`, `qcow2`, `container`, `generic-vagrant-libvirt`, `generic-vagrant-virtualbox`, …) |
| `osbuild_blueprint_name` | `custom` | Names the prepared `<name>.toml` and `build-<name>.sh`. Give every variant its own name, or variants overwrite each other's files |
| `osbuild_output_dir` | `/var/tmp/osbuild-images` | Where the blueprint, build script and image go |
| `osbuild_output_filename` | `<blueprint>-<distro>.iso` | Final image name. Use `.tar` for container types, `.box` for Vagrant box types |
| `osbuild_container_tag` | `localhost/<blueprint>:latest` | Container types only: tag the build script applies after `podman load` |

### Build mode

By default the role builds nothing. It prepares `<osbuild_output_dir>/<blueprint>.toml` and writes `<osbuild_output_dir>/build-<blueprint>.sh` next to it. That script runs the same `image-builder build` command (distro, arch, `--extra-repo` list) the role would run, then copies the newest image to `osbuild_output_filename`. Run it on the build host with `bash`.

| Variable | Default | Description |
|---|---|---|
| `osbuild_only_generate` | `true` | `true`: write blueprint + build script only. `false`: run image-builder in the play |
| `osbuild_build_bootc` | `false` | Take the bootc path instead (see [bootc](#bootc-only)); wins over `osbuild_only_generate` |

Passed as `-e` extra vars, both arrive as strings that outrank the role's
`set_fact` normalization — `-e osbuild_only_generate=false` is the truthy
string `"false"` until the role casts it with `| bool` at each use site
(`roles/osbuild/tasks/select_build_mode.yml`).

These apply only with `osbuild_only_generate: false`:

| Variable | Default | Description |
|---|---|---|
| `osbuild_progress_interval` | `30` | Seconds between `async_status` retries while the play waits for the build (clamped to at least 1 second and at most `osbuild_build_timeout`, `tasks/build.yml`) |
| `osbuild_build_timeout` | `14400` | Seconds before the in-play build is abandoned; also the async job window and the basis of the wait task's retry count (`osbuild_build_timeout // poll delay + 10`) |
| `osbuild_build_retries` | `1` | Extra attempts after a failed build (60 s pause before each) |
| `osbuild_verbose` | `false` | Print the image-builder command before running it |
| `osbuild_keep_logs` | `true` | Write image-builder stdout/stderr to `osbuild_log_dir` on failure |
| `osbuild_log_dir` | `/var/tmp/osbuild-logs` | Failure log directory |

This table is the canonical reference for the wait-tuning variables,
including the clamping rules; the root README's
[Build Progress](../../README.md#build-progress) section carries an
operator-facing copy.

### Blueprint

The blueprint comes from one of two places:

- **Components** (`osbuild_blueprint_components`): the role merges component files with a static frame into one blueprint. The component files in `files/<distro>/<major>/<arch>/components/` are the only package data. See [Composing a Blueprint from Components](#composing-a-blueprint-from-components).
- **Static file** (`osbuild_static_blueprint_path`): copied as is when `osbuild_blueprint_components` is empty. Package and locale variables below do not apply. bootc builds always need components.

| Variable | Default | Applies to | Description |
|---|---|---|---|
| `osbuild_blueprint_components` | `[]` | components, bootc | Component files to merge, in order. The only variable that selects packages |
| `osbuild_components_dir` | `<distro>/<ver>/<arch>/components` | components | Directory of component files, relative to the role's `files/`. Follows `osbuild_distro` |
| `osbuild_blueprint_frame_path` | `<distro>/<ver>/<arch>/frames/workstation.toml` | components | Static, non-composable part of the blueprint. `frames/container.toml` serves the CUDA container |
| `osbuild_static_blueprint_path` | `""` | static | Blueprint to copy, relative to the role's `files/` |
| `osbuild_target_distribution` | from `osbuild_distro` | components, bootc | Picks the component directory: `fedora-*` → `fedora/`, `rocky-*` → `rocky/`, `almalinux-*` → `almalinux/`; otherwise the build host's distribution |
| `osbuild_extra_packages` | `[]` | components | Packages added on top of the components |
| `osbuild_package_pins` | `{}` | components | `{package: version}`; unpinned packages get `*` |
| `osbuild_blueprint_version` | `1.0.0` | components, bootc | Blueprint / image version label |
| `osbuild_blueprint_description` | `Custom Workstation` | components | Blueprint description |
| `osbuild_timezone` | `America/New_York` | installer | Also rendered into the kickstart |
| `osbuild_locale` | `en_US.UTF-8` | installer | Also rendered into the kickstart |
| `osbuild_keyboard` | `us` | installer | Also rendered into the kickstart |
| `osbuild_flathub_enabled` | `true` | both | Ship the Flathub system remote (see [Flathub Remote](#flathub-remote)) |

### Installer

ISO image types only. Details in [Installer Kickstart](#installer-kickstart) and [First-Login Splash](#first-login-splash-yadm-dotfiles). An intent (`playbooks/build.yml`, `tasks/intent.yml`) sets the first block; the sizing variables are role defaults an intent never changes.

| Variable | Intent field | Default | Description |
|---|---|---|---|
| `osbuild_users` | `users` | `[]` | Users the kickstart creates: `name`, `gecos`, optional `groups`, `uid`, `ssh_pubkey`. Required with the kickstart |
| `osbuild_disk_size_gib` | `disk.size_gib` | `0` | Declared target disk size; volume sizes are computed from it. Required with the kickstart |
| `osbuild_disk_encrypt` | `disk.encrypt` | `false` | LUKS on the physical volume; the installer asks for the passphrase |
| `osbuild_disk_tmp` | `disk.tmp` | `tmpfs` | `/tmp` in the compliant layout: `tmpfs` (fstab line) or `lv` (8 GiB volume) |
| `osbuild_disk_serial` | `disk.serial` | `""` | Abort unless the selected disk has this serial |
| `osbuild_hardening` | `hardening` | `none` | `none` → simple layout; a profile → compliant layout + audit policy |
| `osbuild_remote_logging` | `remote_logging` | `{enabled: false}` | See [OpenSCAP Profiles](#openscap-profiles) |
| `osbuild_locale`, `osbuild_keyboard`, `osbuild_timezone` | `locale.*` | `en_US.UTF-8`, `us`, `America/New_York` | Kickstart `lang`, `keyboard`, `timezone` |
| `osbuild_kickstart_mode` | `kickstart_mode` | `text` | Installer display mode: `text` (default), `cmdline` (fully non-interactive), or `graphical` (auto-selected when users or disk layout are omitted) |

| Variable | Default | Description |
|---|---|---|
| `osbuild_kickstart_enabled` | `true` | Embed the installer kickstart in the blueprint |
| `osbuild_kickstart_countdown` | `30` | Seconds the target disk is shown before partitioning; any key aborts |
| `osbuild_kickstart_sudoers` | `false` | Ship `/etc/sudoers.d/90-wheel-nopasswd` (passwordless sudo for `wheel`). Off by default; the CIS and PCI-DSS profiles flag it |
| `osbuild_firstboot_enabled` | `true` | First-login yadm dotfiles splash (desktop images) |
| `osbuild_kickstart_file` | `kickstart/syncopated.ks.j2` | Kickstart template under `templates/`; set only to use your own template |
| `osbuild_output_owner` | connecting user (`playbooks/build.yml`) | Owner of the generated files |
| `osbuild_output_mode` | `0644` (`0600` with remote logging) | Mode of the blueprint, build script and image; the credentials file is always 0600. The build process itself resets the umask to `0022` (`templates/image-builder-build.sh.j2`, `library/osbuild_image_build`), so a hardened login shell (CIS umask `027`) cannot leak `0640` modes into the installer rootfs — `/etc/machine-id` must stay world-readable (`0644`) for dbus-broker to start |
| `osbuild_controller_python` | `ansible_playbook_python` | Must import `passlib` (checked before anything else) |
| `osbuild_audit_policy`, `osbuild_audit_warn_free_percent`, `osbuild_audit_admin_free_percent` | see defaults | Per-profile auditd cap and audit volume; warning (25) and rotation (10) thresholds |

Volume sizing (see [Layout](#layout)): `osbuild_kickstart_reserve_max_gib` (`64`, both layouts) and

| Simple layout (`hardening: none`) | Default | Description |
|---|---|---|
| `osbuild_kickstart_reserve_percent` | `8` | Share of the usable space left unassigned in `vg00` for growing volumes later |
| `osbuild_kickstart_root_min_gib` / `_root_max_gib` / `_root_weight` | `20` / `64` / `1` | `/` minimum, maximum and share of the shared space |
| `osbuild_kickstart_usr_min_gib` / `_usr_max_gib` / `_usr_weight` | `30` / `110` / `3` | `/usr` |
| `osbuild_kickstart_var_min_gib` / `_var_max_gib` / `_var_weight` | `30` / `110` / `3` | `/var` |
| `osbuild_kickstart_home_min_gib` / `_home_weight` | `20` / `5` | `/home` has no maximum; it is dropped (a directory on `/`) when the minimums do not fit with it |

| Compliant layout (any hardening profile) | Default | Description |
|---|---|---|
| `osbuild_kickstart_compliant_root_gib` / `_usr_gib` | `35` / `60` | `/`, `/usr` |
| `osbuild_kickstart_compliant_tmp_gib` | `8` | `/tmp` (volume or tmpfs limit) |
| `osbuild_kickstart_compliant_var_tmp_gib` / `_var_log_gib` | `8` / `10` | `/var/tmp`, `/var/log` |
| `osbuild_kickstart_compliant_var_min_gib` / `_var_max_gib` / `_var_weight` | `40` / `185` / `2` | `/var` minimum, maximum and share |
| `osbuild_kickstart_compliant_home_min_gib` / `_home_weight` | `10` / `5` | `/home` minimum and share; no maximum |
| `osbuild_kickstart_compliant_reserve_percent` | `8` | Share of the usable space left unassigned in `vg00` |

`/var/log/audit` comes from `osbuild_audit_policy` (4 GiB CIS/PCI-DSS, 10 GiB HIPAA). Selecting a component in `osbuild_kickstart_cuda_components` (`nvidia`, `cuda-container`) raises `/usr` to `osbuild_kickstart_cuda_usr_gib` (80) in both layouts.

### Build host variables

| Variable | Default | Description |
|---|---|---|
| `osbuild_host_packages` | per distribution | Packages installed on the build host (image-builder, osbuild, …) |
| `osbuild_work_dir` | `/var/lib/osbuild-composer` | Free space is checked on its parent filesystem |
| `osbuild_min_disk_space` | `50` | GB that must be free there, or the play fails |
| `osbuild_gpgkey_cache_dir` | `<work_dir>/gpgkeys` | Cache for repository GPG keys |

### bootc only

Used only with `osbuild_build_bootc: true`. ISO installers create no user at build time (Anaconda asks for one), so the user variables apply here only.

| Variable | Default | Description |
|---|---|---|
| `osbuild_bootc_base_image` | `quay.io/fedora/fedora-bootc:43` | Base image for the Containerfile |
| `osbuild_bootc_image_name` / `osbuild_bootc_image_tag` | `quay.io/syncopated/<blueprint>` / `latest` | Resulting image |
| `osbuild_bootc_workspace` | `/tmp/bootc-workspace` | Containerfile build context |
| `osbuild_bootc_build_disk_image` | `false` | Also build a disk image from the container |
| `osbuild_bootc_image_type` | `qcow2` | Disk image type (`qcow2`, `iso`, `raw`) |
| `osbuild_bootc_rootfs` | `btrfs` | Root filesystem of the disk image |
| `osbuild_bootc_output_dir` | `<output_dir>/bootc` | Disk image output |
| `osbuild_bootc_build_timeout` | `7200` | Seconds |
| `osbuild_bootc_enable_podman_socket` | `true` | Enable the podman socket on the build host |
| `osbuild_user_name`, `osbuild_user_description`, `osbuild_user_password`, `osbuild_user_groups`, `osbuild_user_ssh_key` | `osadmin`, …, a hash, `[wheel, libvirt]`, empty | User created in the image (change the password hash) |
| `osbuild_hostname` | `workstation` | Image hostname |
| `osbuild_include_fstab`, `osbuild_kernel_cmdline_snippets` | `false`, `[]` | Build-time options for `files/bootc/build.yml` |

## Build Mechanics

### Composing a Blueprint from Components

A component is a YAML file in `files/<distro>/<ver>/<arch>/components/<name>.yml`:

```yaml
label: "NVIDIA proprietary driver, CUDA toolkit and container toolkit"
repo_urls:                 # become --extra-repo
  - "https://developer.download.nvidia.com/compute/cuda/repos/rhel10/x86_64"
services: ["nvidia-cdi-refresh", "nvidia-persistenced"]
kernel_args: ["rd.driver.blacklist=nouveau", "nvidia-drm.modeset=1"]
fragment: nvidia.toml      # optional; [[customizations.files]] / [[customizations.repositories]] appended as is
flatpaks: []               # optional; bootc builds install these from Flathub
bootc_repos: []            # optional; shell snippets that add repos in bootc builds
copr_repos: []             # optional; COPR repos enabled in bootc builds
packages:                  # "@name" is a comps group
  - "nvidia-driver"
  - "cuda-toolkit"
```

`packages`, `services` and `kernel_args` are merged across the selected components and de-duplicated; the composed blueprint exists in no file on disk — it is the merge of the selected components and the frame, written out only when the role renders it. `osbuild_extra_packages` and `osbuild_package_pins` still apply. `templates/blueprint-components.toml.j2` renders the result after the blueprint header and `[customizations] hostname = osbuild_hostname`, followed by the frame and each fragment. Because `repo_urls` flow into `--extra-repo`, dropping a component drops its repositories. A fragment may contain only array-of-tables (`[[...]]`) entries: the role renders `[customizations.kernel]` and `[customizations.services]` itself.

Six targets ship component files and a `frames/workstation.toml`: `rocky/10`, `rocky/9`, `almalinux/10`, `almalinux/9`, `fedora/43` and `fedora/44` (all `x86_64`):

| Target | Shared components | Additions |
|---|---|---|
| `rocky/10` | `base`, `anaconda`, `gnome-desktop`, `desktop`, `fonts`, `audio`, `multimedia`, `intel-graphics`, `development`, `containers-virt`, `cockpit`, `nvidia` | `gui-toolkit`, `intel-oneapi`, `syncopated` (the b08x/syncopated COPR), `openscap-cis-l2-workstation`, `openscap-hipaa`, `openscap-pci-dss` ([OpenSCAP Profiles](#openscap-profiles)), `cuda-container` for `frames/container.toml` |
| `rocky/9` | the same shared names | — |
| `almalinux/10` | the same shared names | `gui-toolkit`, `syncopated` (the b08x/syncopated COPR), `openscap-cis-l2-workstation`, `openscap-hipaa`, `openscap-pci-dss` ([OpenSCAP Profiles](#openscap-profiles)) |
| `almalinux/9` | `base`, `anaconda`, `cockpit`, `nas-storage` (SMB/NFS storage host packages: samba, nfs-utils, mdadm, lvm2, btrfs-progs, smartmontools, targetcli, sos) | — |
| `fedora/43` | the same shared names | `sway`, `cosmic-desktop` |
| `fedora/44` | the same shared names | `gui-toolkit`, `toolchain-runtimes`, `syncopated`, `sway`, `cosmic-desktop`, `cosmic-core` (minimal COSMIC core for the container blueprint) |

The schema is documented in `defaults/main.yml`, and `tests/validate_schema.py` checks every component file.

Edit component packages with `scripts/package_tracker.py`:

```bash
python3 scripts/package_tracker.py list --target rocky/10/x86_64
python3 scripts/package_tracker.py search nvtop
python3 scripts/package_tracker.py add --target rocky/10/x86_64 base htop --verify
python3 scripts/package_tracker.py remove --target rocky/10/x86_64 base htop
python3 scripts/package_tracker.py tui
```

`add` appends to the component's `packages:` list and keeps comments and order. A package that another component of the same target already has is refused unless `--force` is given. `remove` refuses to empty a component.

### OpenSCAP Profiles

Rocky 10 and AlmaLinux 10 ship one component per OpenSCAP profile. Each one adds the profile's packages, services and `audit=1 audit_backlog_limit=8192` kernel arguments, and a fragment with `[customizations.openscap]` (profile ID and the target's datastream: `ssg-rhel10-ds.xml` on Rocky 10, `ssg-almalinux10-ds.xml` on AlmaLinux 10). image-builder then runs the profile's remediation against the installed-OS tree at build time (`org.osbuild.oscap.remediation` in the `os` pipeline) and adds `scap-security-guide` and `openscap-scanner` itself.

| `osbuild_hardening` (intent `hardening`) | Component | Profile | `/var/log/audit` | auditd cap |
|---|---|---|---|---|
| `cis-l2-workstation` | `openscap-cis-l2-workstation` | CIS Red Hat Enterprise Linux 10 Benchmark, Level 2 - Workstation | 4 GiB | 32 MB × 16 = 512 MB |
| `pci-dss` | `openscap-pci-dss` | PCI-DSS v4.0.1 | 4 GiB | 32 MB × 16 = 512 MB |
| `hipaa` | `openscap-hipaa` | HIPAA | 10 GiB | 64 MB × 32 = 2 GiB |

An intent sets `hardening`; the role adds the component (`tasks/intent.yml`) and asserts that exactly that `openscap-*` component is selected (`tasks/hardening.yml`), because image-builder accepts one profile per blueprint.

**Workstation tailoring.** A standalone workstation has no central log collector and must never stop because its audit volume filled. The stock profiles demand `max_log_file_action = keep_logs`, a small `max_log_file`, and `single`/`halt`/`suspend`/`email` for the space and disk actions. Each `openscap-*` component lists, in `openscap_unselected`, the rules that check those settings; `tasks/hardening.yml` writes them, with the SSG variable values of `osbuild_openscap_variables`, as a JSON tailoring file (`templates/openscap-tailoring.json.j2`, injected at `osbuild_openscap_tailoring_json`, `/etc/syncopated/openscap-tailoring.json`); the blueprint references it in `[customizations.openscap.json_tailoring]`, image-builder runs `autotailor --json-tailoring` (`org.osbuild.oscap.autotailor`) on it and remediates with the tailored profile `<profile>_syncopated`. The blueprint format's `[customizations.openscap.tailoring]` takes only selected/unselected rules, not variables, so the JSON form is used for every hardened build. `tasks/hardening.yml` then ships the workstation `/etc/audit/auditd.conf` (`templates/auditd.conf.j2`):

- `max_log_file_action = rotate` with the cap above; `admin_space_left_action = rotate` (at 10 % free), `disk_full_action = rotate`, `disk_error_action = syslog`. Nothing halts, suspends or drops to single-user mode.
- `space_left = 25%` with `space_left_action = exec /usr/local/sbin/syncopated-audit-warn`.
- CIS and PCI-DSS also unselect the per-syscall `audit_rules_dac_modification_*` and `audit_rules_file_deletion_events_*` rules, which fire on every file save, chmod and rename of a desktop session. CIS also unselects `audit_rules_unsuccessful_file_modification_*`, which log every `open()` that fails with EACCES/EPERM, including htop's reads of `/proc/<pid>/io` at each refresh (PCI-DSS does not select them). HIPAA keeps every audit rule of the stock profile (including its `-f 2` failure mode).

**Password length.** The intent's `password_min_length` sets `var_password_pam_minlen` (pam_pwquality `minlen`) in the tailoring; remediation writes that value and the tailored scan checks it. Without it the profile's value applies: 14 for CIS, 12 for PCI-DSS. HIPAA does not select the rule, so the role refuses `password_min_length` with `hipaa` or `none`.

No setting is overridden in `%post`: a scan with the tailored profile lists the deviations as *not selected*, not as failed.

**Low-space warning.** `syncopated-audit-warn` (run by auditd at `space_left`, and at boot and hourly by `syncopated-audit-check.timer`) below `osbuild_audit_warn_free_percent` (25) free: logs a warning-priority journal entry (`journalctl -t syncopated-audit`), writes `/etc/motd.d/90-syncopated-audit` and the Cockpit login banner (`/etc/cockpit/issue.cockpit`, wired up in `/etc/cockpit/cockpit.conf` when `cockpit` is selected), and shows logged-in `wheel` users a GNOME critical notification. `/etc/xdg/autostart/syncopated-audit-notify.desktop` repeats the notification at every login while the condition holds. Above the threshold the files are removed again.

**Scans.** `sudo syncopated-scan` evaluates the host against the stock profile and the tailored one (`/usr/share/xml/osbuild-openscap-data/tailoring.xml` or `/oscap_data/tailoring.xml` from image-builder; rebuilt with `autotailor --json-tailoring` from the injected JSON file named in `/etc/sysconfig/syncopated-scan` if neither exists) and writes `stock-` and `tailored-` `arf.xml`/`report.html`, the tailoring and a `summary.txt` to `/var/lib/syncopated/scans/<timestamp>/` (mode 0700).

**Remote logging** (`osbuild_remote_logging`, intent `remote_logging`). Off: `systemd-journal-upload` stays disabled (when its package is in the image) and CIS's `service_systemd-journal-upload_enabled` rule is unselected. On (`enabled: true`, `url`, `ca_cert`, `client_cert`, `client_key` as PEM text or controller paths): `systemd-journal-remote` is installed, `systemd-journal-upload` and `systemd-journald-audit.socket` are enabled, `/etc/systemd/journal-upload.conf.d/50-syncopated.conf` points at the URL, and a unit drop-in passes the keys from `/etc/pki/syncopated/journal-upload/` (mode 0600) as credentials and restarts the uploader every 30 s without a start limit. An unreachable log host only produces log lines; journald keeps every entry locally.

The component files record the `oscap xccdf generate fix` command they came from, and `goals/standalone-workstation-hardening/baseline/` keeps the generated blueprints. Known gaps after remediation: `sudo_remove_nopasswd` fails when `osbuild_kickstart_sudoers` is `true`, and the CIS rules for GNOME, USB and Bluetooth can change desktop behaviour. The kickstart `%post` unmasks and enables `cockpit.socket`, because the CIS remediation can mask it; `9090/tcp` is open in the workstation frame.

### Repositories

image-builder resolves packages only from the target distribution's base repositories and the `--extra-repo` URLs. The role builds that list from two inputs:

| Variable | Default | Description |
|---|---|---|
| `osbuild_sources` | build host's common list, `[]` across families | Repository *names*, looked up in `vars/<build host distribution>.yml` (`osbuild_repo:`). Names missing there are skipped silently |
| `osbuild_distro_sources_fedora` / `osbuild_distro_sources_el` | RPM Fusion, VS Code, Chrome, COPR `b08x/syncopated` (Fedora and EL 10), … | The common lists `osbuild_sources` starts from |
| `osbuild_extra_repo_urls` | `[]` | Repository *URLs* passed through unchanged. The `repo_urls` of each selected component are added |

The names are resolved against the **build host's** distribution, not the target's. The default empties `osbuild_sources` when the target family (Fedora vs EL) differs from the build host's, and intents always empty it: the `repo_urls` of the selected components then supply the target's repositories. A blueprint's `[[customizations.repositories]]` only writes `.repo` files into the image; it does not feed package resolution.

### Installer Kickstart

`templates/kickstart/syncopated.ks.j2` is the kickstart template. `tasks/blueprint.yml` renders and appends it to every prepared blueprint, static or templated, as `[customizations.installer.kickstart]` inside one `blockinfile` block (`# BEGIN/END syncopated-kickstart`), after lines `templates/kickstart.toml.j2` renders:

```
lang en_US.UTF-8
keyboard us
timezone America/New_York --utc
rootpw --lock
user --name=ada --gecos="Ada Lovelace" --groups=wheel,libvirt --iscrypted --password=$6$...
sshkey --username=ada "ssh-ed25519 ..."            # when the user has ssh_pubkey
%pre                                               # writes the generation-time layout
cat >/tmp/syncopated-layout.env <<'EOF'            #   DECLARED_MIB, DISK_SERIAL, COUNTDOWN
cat >/tmp/syncopated-layout.ks <<'EOF'             #   fixed-size logvol lines, @DISK@ placeholders
%end
<templates/kickstart/syncopated.ks.j2, rendered>
%post  tmpfs /tmp fstab line                       # compliant layout, disk.tmp: tmpfs
%post  chage -d 0 <user>                           # new password at first login
%post  systemctl set-default multi-user.target      # console firstboot login on tty1
```

image-builder adds its own `%include` with the payload in front. Edit only `templates/kickstart/syncopated.ks.j2`; its rendered output must not contain three consecutive single quotes (the TOML literal-string delimiter); the role asserts this.

**Display mode (`osbuild_kickstart_mode`, intent `kickstart_mode`).** Defaults to `text` (simplified terminal UI; supports the LUKS passphrase prompt when `disk.encrypt` is true without requiring Wayland/`gnome-kiosk`). Set `cmdline` for 100% hands-off non-interactive CLI deployments (rejected when `disk.encrypt` is true, since `cmdline` aborts on any prompt), or `graphical` for full GUI mode. When a build omits users or a disk layout, `syncopated.ks.j2` automatically selects `graphical`.

**The install asks nothing.** Language, keyboard, timezone, network (DHCP; `network` has no `--device`, so Anaconda uses the first device with link and the initramfs asks DHCP on any interface; `--device=link` made dracut log `No device with link found` when no carrier was up yet), storage, root (locked unless `osbuild_root_enabled`) and the users are set by the kickstart, so Anaconda starts installing on its own and reboots when done. The only possible prompt is the LUKS passphrase when `osbuild_disk_encrypt` is true; no passphrase is ever written to a generated file.

**Credentials** (`tasks/credentials.yml`). Every user gets the initial password `osbuild_initial_password` (default `syncopated`), hashed with SHA-512 and a new random salt on the controller (`passlib`; the play checks for it first). Only the hash reaches the blueprint and the ISO. With `osbuild_root_enabled` (intent `root: {enabled: true}`), root gets the same password instead of `rootpw --lock`. The plaintext is printed once at the end of the play and written to `<osbuild_output_dir>/<name>.credentials.txt`. The `%post` runs `chage -d 0` for each user (and root) and sets `multi-user.target` as the default boot target, so the first login — on the tty1 console, not GDM — asks for a new password; the splash sets `graphical.target` as default and offers to switch to it at the end of firstboot. Supplementary groups are `wheel`, the `user_groups` of the selected components (`libvirt` from `containers-virt`, `render`/`video` from `intel-oneapi`) and the user's own `groups`. The credentials file is mode 0600; the blueprint, the build script and the ISO are `osbuild_output_mode` (0644, or 0600 with remote logging).

**Blueprint restrictions.** image-builder rejects a user kickstart next to `[[customizations.user]]`, `[[customizations.group]]`, `installer.unattended` or `installer.sudo-nopasswd`. No blueprint in this role carries them, and the role fails before the build if a prepared blueprint does. Every blueprint enables `org.fedoraproject.Anaconda.Modules.Users`, which processes the kickstart `user` lines.

**Sudo.** With `osbuild_kickstart_sudoers: true` (default `false`), `/etc/sudoers.d/90-wheel-nopasswd` (mode 0440, `%wheel ALL=(ALL) NOPASSWD: ALL`) is appended as a `[[customizations.files]]` entry (`# BEGIN/END syncopated-sudoers`).

**Target disk.** The `%pre` in `syncopated.ks` picks one disk:

1. Excludes the disk behind `/run/install/repo` or `/run/install/isodir`, and the disk carrying the `inst.stage2=hd:LABEL=...` label.
2. Excludes removable, read-only and USB disks, plus `zram`, `loop` and optical devices.
3. Prefers NVMe disks; among the remaining ones takes the largest.

Then, before anything is written to a disk, it aborts the install (message on tty1, on tty8 and in `/tmp/syncopated-pre.log`) when no disk is left, when `disk.serial` is set and the disk's serial differs, or when the disk is smaller than the declared `disk.size_gib` (both sizes are named). Otherwise it switches to tty8 (tty1 belongs to Anaconda's tmux) and counts down 30 seconds showing the disk's name, model, serial and size; **any key aborts**, the timeout proceeds. Finally it fills the disk name into `/tmp/syncopated-layout.ks`, adds a larger disk's surplus over the declared size to `/home`, and writes `/tmp/partitions.ks`, which the kickstart includes. Only that disk is touched (`ignoredisk --only-use`, `clearpart --drives`). Other internal disks and the install USB keep their data.

#### Layout

Volume sizes are computed when the blueprint is generated (`tasks/disk_layout.yml`, `filter_plugins/disk_layout.py`) from the declared disk size and appear in the kickstart as fixed `logvol --size=` values; the installer does no sizing. A declared size too small for the layout fails the play and names the minimum.

GPT on the chosen disk: an EFI System Partition or biosboot (whatever `reqpart` creates for the platform), a 2 GiB xfs `/boot`, and one LVM physical volume holding volume group `vg00`. All logical volumes are xfs. Sizing works like Anaconda's `default_partitioning` (`min`/`max`) and systemd-repart (`Weight=`): with *usable* = declared size − 4 GiB (variable names without the `osbuild_kickstart_` prefix):

1. **Reserve**: `reserve_percent` of usable, at most `reserve_max_gib`, stays unassigned in `vg00`.
2. **Minimums**: every volume gets its `*_min_gib`. In the simple layout `/home` is dropped (a directory on `/`) when the minimums do not fit with it.
3. **Shared space**: what is left is divided in proportion to the `*_weight` values. A volume that reaches its `*_max_gib` stops growing and the others share its surplus (`/home` has no maximum). Space no volume can take stays unassigned.

The minimums come from a measured install of the NVIDIA workstation image: `/` 5 GiB, `/usr` 17 GiB and `/var` 5 GiB used right after installation.

Simple layout (`hardening: none`) with the defaults; the smallest declared size is 91 GiB (146 GiB with `nvidia`/`cuda-container`, which raise `/usr` to 80 GiB):

| Declared disk | `/` | `/usr` | `/var` | `/home` | Unassigned in `vg00` |
|---|---|---|---|---|---|
| 100 GiB | 21.2 GiB | 33.6 GiB | 33.6 GiB | on `/` | 7.7 GiB |
| 119 GiB | 20.5 GiB | 31.5 GiB | 31.5 GiB | 22.4 GiB | 9.2 GiB |
| 233 GiB | 29.2 GiB | 57.7 GiB | 57.7 GiB | 66.1 GiB | 18.3 GiB |
| 476 GiB | 49 GiB | 110 GiB | 110 GiB | 165.2 GiB | 37.8 GiB |
| 931 GiB | 64 GiB | 110 GiB | 110 GiB | 579 GiB | 64 GiB |
| 2000 GiB | 64 GiB | 110 GiB | 110 GiB | 1648 GiB | 64 GiB |

These are the sizes the installer `%pre` computed before sizing moved to generation time; `tests/test_disk_sizing.py` pins them. On a disk larger than declared, `/home` gets the difference on top.

XFS can grow but not shrink. The maxima and the reserve keep space available for whichever volume fills first; a volume that is too large cannot give space back.

#### Compliant layout

Any hardening profile replaces the layout above with the separate mounts that the CIS, PCI-DSS and HIPAA OpenSCAP profiles scan for (see [OpenSCAP Profiles](#openscap-profiles)). Disk selection, the 2 GiB `/boot` and `vg00` are the same. With *usable* = declared size − 4 GiB:

1. **Reserve**: `compliant_reserve_percent` (8 %) of usable, at most `reserve_max_gib` (64 GiB), stays unassigned in `vg00`.
2. Fixed volumes: `/` 35 GiB, `/usr` 60 GiB (80 with CUDA), `/var/tmp` 8 GiB, `/var/log` 10 GiB, `/var/log/audit` 4 GiB (CIS, PCI-DSS) or 10 GiB (HIPAA), and `/tmp` 8 GiB with `disk.tmp: lv`.
3. **`/var`** (at least 40 GiB, at most 185 GiB; it holds podman images, flatpaks and libvirt disks) and **`/home`** (at least 10 GiB, no maximum) get their minimums, then share the rest 2:5.

Mount options are set in the kickstart (`logvol --fsoptions`), not by the build-time remediation, because Anaconda writes `/etc/fstab` at install time:

| Mount | Options |
|---|---|
| `/boot` | `nodev,nosuid` |
| `/home`, `/var` | `nodev,nosuid,noatime` |
| `/usr` | `nodev,noatime` |
| `/var/tmp`, `/var/log`, `/var/log/audit` | `nodev,nosuid,noexec,noatime` |
| `/tmp` (tmpfs or volume) | `nodev,nosuid,noexec` |

The smallest declared size is 186 GiB for CIS/PCI-DSS and 193 GiB for HIPAA (208 / 214 GiB with CUDA):

| Declared disk | `/var/log/audit` | `/var` | `/home` | Unassigned |
|---|---|---|---|---|
| 186 GiB | 4 GiB | 40.1 GiB | 10.3 GiB | 14.6 GiB |
| 476 GiB | 4 GiB | 116.4 GiB | 200.9 GiB | 37.8 GiB |
| 931 GiB | 4 GiB | 185 GiB | 561 GiB | 64 GiB |
| 476 GiB (HIPAA) | 10 GiB | 114.6 GiB | 196.6 GiB | 37.8 GiB |

`/tmp` as tmpfs may still fail a profile's `partition_for_tmp` rule, which asks for "its own partition or logical volume"; use `disk.tmp: lv` to satisfy it. `noexec` on `/var/tmp` can break tools that run from there, so test the first `dnf update` on a new image. Installed-system `/tmp` content is lost on every boot with tmpfs.

#### When a volume fills up

What breaks first:

| Volume | Effect |
|---|---|
| `/` | Logins and services that write to `/etc`, `/root` or `/tmp` fail |
| `/usr` | `dnf` refuses transactions (RPM checks space before changing anything); model downloads into `/usr/share/ollama` fail |
| `/var` | journald stops writing; `dnf` fails (cache, RPM database); libvirt pauses running VMs on write errors; podman and flatpak installs fail |
| `/home` | User applications fail to save |

Procedure, in order:

1. **Find what grew.**

   ```bash
   df -h / /usr /var /home
   sudo vgs vg00                                   # VFree = unassigned space
   sudo du -xh --max-depth=2 /var | sort -h | tail # -x: stay on this filesystem
   ```

2. **Remove what is not needed.**

   ```bash
   sudo journalctl --vacuum-size=500M
   sudo dnf clean all
   flatpak uninstall --unused
   podman system prune                # and/or: docker system prune
   sudo virsh vol-list default        # then virsh vol-delete for unused images
   ```

3. **Grow the volume from the reserve.** Online, no reboot; `-r` grows the xfs filesystem in the same step.

   ```bash
   sudo lvextend -r -L +64G vg00/var
   ```

4. **Move data that does not belong on that volume.**
   - libvirt images: define a storage pool on `/home` or another disk (`virsh pool-define-as`).
   - Ollama models: `OLLAMA_MODELS=/var/lib/ollama/models` (or a path under `/home`) in a systemd drop-in for `ollama.service`, so models stop landing in `/usr/share/ollama`.
   - Flatpak: install large apps with `flatpak --user`, which stores them under `~/.local/share/flatpak`.

5. **Add a disk when `vg00` has no free space left.** `pvcreate` destroys the contents of the disk.

   ```bash
   sudo pvcreate /dev/sdX
   sudo vgextend vg00 /dev/sdX
   sudo lvextend -r -L +200G vg00/var
   ```

6. **Shrinking another volume is not possible in place.** Back it up, remove and recreate it smaller (`lvremove`, `lvcreate`, `mkfs.xfs`), restore, then grow the full volume.

**Disable.** `osbuild_kickstart_enabled: false` prepares blueprints without the kickstart; Anaconda then shows its full hub. `osbuild_kickstart_sudoers: false` drops the sudoers file.

**Tests.**

```bash
pip install pykickstart                                                 # provides ksvalidator
python3 -m pytest tests/test_disk_sizing.py tests/test_intent.py        # sizing math; rendered kickstarts (ksvalidator -v RHEL10)
bats roles/osbuild/tests/kickstart/                                     # %pre with stubbed lsblk/findmnt/blkid/chvt
ansible-playbook roles/osbuild/tests/validate_kickstart_injection.yml \
  -e ksvalidator=$(which ksvalidator)                                   # enabled x2, disabled, conflict rejected
SYNCOPATED_VM_ISO=<iso> python3 -m pytest tests/test_vm_install.py -s   # unattended install in QEMU/KVM
```

### First-Login Splash (yadm dotfiles)

One plain bash script, `files/firstboot/syncopated-firstboot`, runs the two-stage first-login flow. The installed system boots to `multi-user.target` — the kickstart `%post` sets it — so the profile hook `/etc/profile.d/syncopated-firstboot.sh` fires **stage 1** (`syncopated-firstboot --stage 1`) at the first interactive tty1 console login: it updates the system with `dnf`, sets up language toolchains (rbenv global Ruby, uv-managed Python, pipx, Bun), runs the armed `ansible-pull`, verifies the machine pull marker `~/.initial-firstboot`, and raises the default boot target to `graphical.target`. The reboot then lands the user in the graphical greeter, where the XDG autostart entry fires **stage 2** (`syncopated-firstboot --stage 2`): an offer to AUTO-RUN `yadm clone --bootstrap` for the dotfiles repository (`https://github.com/b08x/dots.git`) — delegated to yadm's own bootstrap orchestrator (drift preflight, step registry, retry/skip/abort), never reimplemented — or to print the command, or to skip for this machine. With no argument the script detects the mode (no graphical session and no machine marker → stage 1; graphical session and stage 2 not done → stage 2; otherwise a summary splash). The script contains no build-time substitutions; it reads `NAME` and `VERSION_ID` from `/etc/os-release` when it runs, so the same bytes go into every distro's image.

`tasks/blueprint.yml` appends the firstboot files to every prepared blueprint, static or composed, inside one `blockinfile` block (`# BEGIN/END syncopated-firstboot`). The blueprints in `files/` and `templates/blueprint-components.toml.j2` do not contain copies. Edit only `files/firstboot/`; the one exception is `/etc/syncopated-user.conf`, which is rendered from the Jinja2 template `templates/syncopated-user.conf.j2` (see [Firstboot Environment Scripts](#firstboot-environment-scripts)).

| Installed path | Mode | Purpose |
|---|---|---|
| `/usr/local/bin/syncopated-firstboot` | 0755 | Two-stage splash: stage 1 (update, toolchains, armed pull, marker verify, graphical target, reboot offer, tool report) and stage 2 (the yadm dotfiles offer) |
| `/usr/local/bin/syncopated-firstboot-launcher` | 0755 | Opens a terminal running stage 2 unless the user's stage-2 marker (or legacy `firstboot.done`) exists |
| `/etc/xdg/autostart/syncopated-firstboot.desktop` | 0644 | Starts the launcher at graphical login |
| `/etc/profile.d/syncopated-firstboot.sh` | 0644 | Runs stage 1 (`--stage 1`) on interactive tty1 logins while the machine pull marker `~/.initial-firstboot` is absent; sources `/etc/profile.d/syncopated-path.sh` first, because `/etc/profile.d` collates `syncopated-firstboot.sh` before `syncopated-path.sh` |
| `/usr/local/bin/syncopated-toolchains` | 0755 | Sets up rbenv global Ruby, uv-managed Python, pipx and Bun |
| `/etc/profile.d/syncopated-path.sh` | 0644 | Deterministic 7-entry PATH (no Linuxbrew, oneAPI, or ad-hoc paths); re-applies rbenv shims, because `/etc/profile.d` collates `rbenv.sh` before this script |
| `/etc/profile.d/rbenv.sh` | 0644 | Initializes rbenv shims for all login shells |
| `/etc/syncopated-user.conf` | 0644 | Sets `WORKSTATION_USER` for deterministic `local.yml` user resolution |

**Stage 1** runs these steps in order (the profile hook fires it only while
`~/.initial-firstboot` is absent):

1. Waits up to 30 s for the network, then runs `sudo dnf -y upgrade --refresh` in the terminal. A failed update is reported and setup continues; without `dnf` the step is skipped.
2. Sets up language toolchains by running `/usr/local/bin/syncopated-toolchains`. This installs rbenv global Ruby (4.0.4 by default), uv-managed Python (3.14 by default) with a `python3` symlink in `~/.local/bin`, pipx, and Bun (via `bun.sh`). The step is skipped when `syncopated-toolchains` is not in the image. A failing sub-step makes `syncopated-toolchains` exit non-zero, so the step is marked ✗ (failed); errors are reported but do not stop setup. `ensure_user_path` in both scripts re-adds `~/.local/bin`, `~/.cargo/bin`, `~/go/bin`, `~/.bun/bin`, and the rbenv shims at runtime, so installed tools are usable mid-firstboot without a fresh login.
3. If `/etc/syncopated-ansible-pull.conf` is readable — both `osbuild_ansible_pull_repo` and `osbuild_ansible_pull_args` were non-empty at build time — runs `sudo ansible-pull -U <repo> <args>` right after the update (see the **ansible-pull** paragraph below). A failure is reported and setup continues.
4. After a successful pull, verifies the machine pull marker `~/.initial-firstboot` exists — that pull is the marker's single writer, on full-tag runs only. A missing marker (partial tag run) is a warning; stage 1 does not write it.
5. If `gdm`, `lightdm`, or `sddm` is installed and the default target is not `graphical.target`, runs `sudo systemctl set-default graphical.target`. The installed system initially boots into `multi-user.target` — the kickstart `%post` sets it — so this step raises the default at the end of stage 1. Apart from the package update and the optional reboot, these are the only system changes. The script does not set DNF repo priorities or install flatpaks.
6. If the update installed anything (dnf did not print `Nothing to do.`), offers **Reboot now** or **Continue setup**. **Reboot now** runs `sudo systemctl reboot` and does not end stage 1 — the machine pull marker, not a reboot, is what silences the hook.
7. Prints a ready/missing report for `git yadm gum ansible podman zsh flatpak nvidia-smi ruby uv rbenv bun`. Missing tools do not change the exit status.
8. When a display manager is installed, asks **Default boot target is now graphical.target. Switch to graphical desktop now?** — **Start graphical desktop** runs `sudo systemctl isolate graphical.target`; **Stay in console** keeps the text session. Without a display manager the prompt is skipped.

**Stage 2** (graphical autostart, gated on the per-user
`~/.local/state/syncopated/firstboot-stage2.done` marker — the legacy
`firstboot.done` also counts as done) shows the step registry
`yadm → clone+bootstrap → report` and offers **Run yadm setup now** /
**Show commands** / **Skip for this machine**:

- **Run yadm setup now** downloads `yadm` to `~/.local/bin/yadm` (`curl -fsSL`, mode 0755) when it is missing, then executes exactly

  ```bash
  yadm clone --bootstrap https://github.com/b08x/dots.git
  ```

  delegating drift preflight, the bootstrap step registry, and retry/skip/abort to the yadm bootstrap orchestrator; per-step failures offer Retry / Show commands / Abort. On completion it writes the stage-2 marker.
- **Show commands** prints the command above (and installs yadm when it is missing; on download failure the equivalent `mkdir -p ~/.local/bin && curl … && chmod 0755 …` line is printed instead). `SYNCOPATED_DOTFILES_URL` and `SYNCOPATED_YADM_URL` change the clone and download URLs.
- **Skip for this machine** writes the stage-2 marker with a `declined` note and exits `RC_SKIPPED` (2); the offer never nags again but stays runnable by name.

Without `gum`, the script uses plain-text prompts and output. The launcher sets `SYNCOPATED_PAUSE_ON_EXIT=1`, so the window waits for Enter and the printed commands stay on screen.

**Splash.** The script first clears the terminal and draws the Syncopated logo as ASCII art, centered and revealed row by row. The mark is violet and the wordmark is ember. It then waits at a pulsing `press enter to begin` prompt. Colors are 24-bit when `COLORTERM` is `truecolor` or `24bit`, and 256-color otherwise. A terminal narrower than the art shows only the mark. When stdin or stdout is not a terminal, the script prints the art uncolored and continues without waiting. `SYNCOPATED_NO_ANIM=1` removes the row-by-row delay. The same palette colors `gum` prompts and borders. Any `GUM_CHOOSE_*` variable already set in the environment overrides it.

**Markers.** Two markers gate the automatic triggers, never a by-name run. The machine pull marker `~/.initial-firstboot` (the primary workstation user's home, `root:root 0644`, one ISO-8601 timestamp) is written ONCE by the workstation ansible pull after a full-tag run — this script and the tty1 hook only `test -f` it; while it is absent the hook re-fires stage 1 at each console login. The per-user stage-2 marker `~/.local/state/syncopated/firstboot-stage2.done` (or `$XDG_STATE_HOME/syncopated/firstboot-stage2.done`) is written by stage 2 on completion, or on Skip with a `declined` note; while it exists the XDG launcher does nothing at login, for that user only. The legacy single-stage marker `firstboot.done` is read-compat only: its existence counts stage 2 as done — so machines already onboarded by the previous splash are never nagged — and it is never written again.

**Rerun.** Run `syncopated-firstboot --stage 1` (or `--stage 2`) from any terminal to see that stage's flow and report regardless of markers, or invoke the script by name for the mode-detected stage. The markers gate only the automatic triggers. To restore the stage-2 offer at login, delete `firstboot-stage2.done`; to restore stage 1 at the console, remove `~/.initial-firstboot`.

**ansible-pull.** Set both variables in the playbook (a string `osbuild_ansible_pull_args` is split on whitespace):

```yaml
osbuild_ansible_pull_repo: https://github.com/example/pull.git
osbuild_ansible_pull_args: ["-C", "main", "-i", "localhost,", "local.yml"]
```

`tasks/blueprint.yml` then appends `/etc/syncopated-ansible-pull.conf` (a sourced shell file with `ANSIBLE_PULL_REPO` and the array `ANSIBLE_PULL_ARGS`) to the blueprint. If either variable is empty, no file is written and stage 1 has no `ansible_pull` step. The role defaults arm both variables (`https://gitlab.com/syncopatedX/workstation.git` / `-C development -i localhost, local.yml`), so every firstboot-enabled ISO bakes the conf; a profile loaded via `-e @profiles/<name>.yml` overrides either key per image, and `osbuild_ansible_pull_repo: ""` disables the pull explicitly. The image needs `ansible-core` and `git`; without `ansible-pull` the step is skipped with a warning. Stage 1 re-fires at every console login until the machine marker exists, so the pulled playbook must be idempotent (its second run reports zero changes and writes no new marker — partial-tag runs deliberately write no marker).

**Disable.** Set `osbuild_firstboot_enabled: false` to prepare blueprints without these files.

**Tests.**

```bash
shellcheck -x roles/osbuild/files/firstboot/syncopated-firstboot{,-launcher} roles/osbuild/files/firstboot/syncopated-toolchains roles/osbuild/files/firstboot/syncopated-path.sh roles/osbuild/files/firstboot/rbenv.sh roles/osbuild/files/firstboot/syncopated-firstboot.sh
bats roles/osbuild/tests/firstboot/                                  # stubbed yadm/gum/sudo/systemctl/dnf; asserts yadm and git are never run; curl runs only to download a missing yadm
ansible-playbook roles/osbuild/tests/validate_firstboot_injection.yml  # all blueprints, run twice
```

### Firstboot Environment Scripts

Four additional scripts ship alongside the firstboot splash to provide a deterministic environment on the installed workstation. They are injected by `tasks/blueprint.yml` inside the same `blockinfile` block.

**`/etc/profile.d/syncopated-path.sh`** — Sets a deterministic 7-entry `PATH` sourced by `/etc/profile`:

```
$HOME/.local/bin : $HOME/.cargo/bin : $HOME/go/bin : $HOME/.bun/bin : /usr/local/bin : /usr/bin : /bin
```

Linuxbrew (`/home/linuxbrew/.linuxbrew`), Intel oneAPI (`/opt/intel/oneapi`), environment-modules, and ad-hoc user paths (`~/Tools/bin`, `~/Workspace/bin`) are explicitly excluded. `~/.local/bin` is first so uv-managed tools, pipx, and user pip installs take precedence over system packages. Because `/etc/profile.d` collates `rbenv.sh` before this script, the PATH assignment would drop the rbenv shims directory, so the script re-applies the shims after setting the PATH. A build-time assertion in `tasks/blueprint.yml` verifies the PATH assignment is safe and deterministic.

**`/etc/profile.d/rbenv.sh`** — Initializes rbenv shims for all login shells. Sets `RBENV_ROOT` to `~/.rbenv` and runs `rbenv init -` when rbenv is available.

**`/usr/local/bin/syncopated-toolchains`** — Sets up language toolchains at first login. Runs as the logged-in user (refuses root). Idempotent: every step checks before acting.

- **Ruby**: Installs Ruby 4.0.4 via `rbenv install` (requires `gcc`, `make`, and the C build headers shipped by the `toolchain-runtimes` component), sets it as `rbenv global`, and configures `~/.gemrc` with `--user-install`. `RUBY_BUILD_CURL_OPTS` retries transient download failures (`--retry 5`); a failed install prints an error and makes the script exit non-zero.
- **Python**: Installs Python 3.14 via `uv python install --managed-python`, symlinks `~/.local/bin/python3` to the uv-managed binary (not `/usr/bin/python3`), and installs `pipx` via `uv tool install`.
- **Bun**: Installs Bun via `bun.sh` (not in Fedora DNF repos), retrying up to three times on download failure. Lands in `~/.bun/bin`, already on `PATH`.

The script is called by `syncopated-firstboot` as the `toolchains` step. It exits non-zero when any sub-step fails, so the splash marks that step ✗ (failed). Environment overrides: `SYNCOPATED_RUBY_VERSION`, `SYNCOPATED_UV_PYTHON_VERSION`, `SYNCOPATED_SKIP_RBENV_INSTALL`. A build-time assertion verifies `syncopated-firstboot` calls `syncopated-toolchains` when the script is injected.

**`/etc/syncopated-user.conf`** — Sets `WORKSTATION_USER` to the first installer user's name. This file is the one firstboot artifact that is not a static copy from `files/firstboot/`: `templates/firstboot-files.toml.j2` renders `templates/syncopated-user.conf.j2` — whose single data line is `WORKSTATION_USER={{ osbuild_users[0].name }}` — into the blueprint's `[[customizations.files]]` block whenever the intent defines at least one user, so the value is baked in from the intent itself; edit the intent, not the template. `local.yml` reads this file to resolve `workstation_user` without `lookup('env', 'USER')`, making non-interactive `ansible-pull` runs deterministic, and `tasks/intent.yml` asserts the first user has `uid: 1000`.

A build-time assertion in `tasks/components.yml` rejects any component that includes Linuxbrew or Homebrew packages (`linuxbrew`, `homebrew`, `brew-cask`); the image uses DNF only.

### Flathub Remote

With `osbuild_flathub_enabled: true` (default), `tasks/blueprint.yml` appends `files/flatpak/flathub.flatpakrepo` to every prepared blueprint as `/etc/flatpak/remotes.d/flathub.flatpakrepo` (`# BEGIN/END syncopated-flathub`). flatpak imports every `*.flatpakrepo` in that directory as a system remote (`man flatpak`), so the installed system has the `flathub` remote without network access during installation; it is the image-time equivalent of:

```yaml
- community.general.flatpak_remote:
    name: flathub
    flatpakrepo_url: https://dl.flathub.org/repo/flathub.flatpakrepo
    method: system
```

- The `flatpak` package must be in the image. No frame lists packages — the selected components supply them — so it must arrive through a component's `packages:` list (the `gnome-desktop` component lists `gnome-software`, which requires it). The block cannot add `[[packages]]`: in a composed blueprint the package list is an inline array rendered by `templates/blueprint-components.toml.j2`.
- On Fedora the file overrides the filtered Flathub from `fedora-flathub-remote` (`/usr/share/flatpak/remotes.d/flathub.flatpakrepo`): files in `/etc` take precedence.
- The file embeds Flathub's signing key (fingerprint `6E5C05D979C76DAF93C081354184DD4D907A7CAE`, expires 2027-06-14). Refresh it when Flathub rotates the key:

  ```bash
  curl -fsSL https://dl.flathub.org/repo/flathub.flatpakrepo -o roles/osbuild/files/flatpak/flathub.flatpakrepo
  ```

- Check on an installed system: `flatpak remotes --system` lists `flathub`.
- The bootc path does not use this block; its build script runs `flatpak remote-add` itself.

## Static Blueprints

This repository ships **no static blueprints**: no blueprint TOMLs live under
`roles/osbuild/files/` — only component files and frames (plus firstboot,
flatpak, hardening, bootc, scripts and Rocky repo-file support files) — and [composing a
blueprint from components](#composing-a-blueprint-from-components) is the
shipped path. The
`osbuild_static_blueprint_path` mechanism is fully supported for blueprints
you author yourself — a hand-written TOML placed under the role's `files/`,
copied as is when `osbuild_blueprint_components` is empty (package and
locale variables do not apply; see [Blueprint](#blueprint)).

A hypothetical author-your-own example — `my-workstation.toml`, written by
you, not shipped by this repository:

```toml
[[packages]]
name = "neovim"
version = "*"

[[packages]]
name = "tmux"
version = "*"

[[customizations.repositories]]
id = "my-repo"
name = "My Custom Repository"
baseurls = ["https://example.com/repo"]
gpgcheck = true
gpgkeys = ["https://example.com/gpgkey"]
enabled = true
```

Consume it through the role:

```yaml
- hosts: builder
  roles:
    - role: osbuild
      vars:
        osbuild_static_blueprint_path: "fedora/43/x86_64/my-workstation.toml"  # your file, placed under the role's files/
```

or call image-builder directly with your blueprint:

```bash
sudo image-builder build image-installer \
    --distro fedora-43 \
    --blueprint my-workstation.toml \
    --output-directory ./output
```

**Users**: a static blueprint must not define `[[customizations.user]]` next
to the kickstart — image-builder rejects it (see [Installer
Kickstart](#installer-kickstart)). Anaconda asks for the user at install
time; adding a user table back requires `osbuild_kickstart_enabled: false`.

### NVIDIA CDI automation

The NVIDIA CDI behavior once documented against a static blueprint ships in
the `nvidia` component: the component enables the `nvidia-cdi-refresh`
service, and its fragment (`components/nvidia.toml`) writes
`/usr/local/bin/nvidia-cdi-generate.sh` and the
`nvidia-cdi-refresh.service` systemd unit, so the installed system
generates the NVIDIA Container Device Interface (CDI) configuration on first
boot:

```bash
# The service waits for NVIDIA device nodes and then generates CDI config
systemctl status nvidia-cdi-refresh.service

# After first boot, GPU containers work immediately:
podman run --rm --device nvidia.com/gpu=all nvidia/cuda:12.4.1-base-ubuntu22.04 nvidia-smi
```

**Why this matters**: Without CDI, GPU containers require `--device` flags for every NVIDIA device node. CDI enables simple `--device nvidia.com/gpu=all` syntax.

On Fedora and Enterprise Linux targets, the NVIDIA fragment configures Negativo 17
repository priority and excludes conflicting packages from RPM Fusion via
`/etc/dnf/repos.override.d/90-negativo17-overrides.repo`, so DNF resolves
the proprietary driver and multimedia stacks cleanly from Negativo 17.

---

## bootc Container Images

The role supports building **bootc container images** for atomic OS updates, based on the [Universal Blue template](https://github.com/ublue-os/image-template).

### Why bootc?

- **Atomic updates**: Full OS updates that either complete entirely or roll back
- **Immutable infrastructure**: OS is never modified at runtime; changes go through image rebuilds
- **Container-native distribution**: Images distributed via OCI registries (Podman, Docker)
- **Atomic Desktops**: Fedora Silverblue, Kinoite, and Universal Blue images support

### Quick Start: Build bootc Container

```yaml
- hosts: localhost
  roles:
    - role: osbuild
      vars:
        osbuild_build_bootc: true
        osbuild_bootc_base_image: "quay.io/fedora/fedora-bootc:43"
        osbuild_blueprint_name: "my-workstation"
        osbuild_blueprint_components: [base, gnome-desktop, sway, nvidia]
```

**Output**: Container image `quay.io/syncopated/my-workstation:latest`

**Use it**:

```bash
# On a bootc system (Silverblue, Kinoite, Bazzite, etc.)
sudo bootc switch quay.io/syncopated/my-workstation:latest
sudo systemctl reboot
```

### Build Bootable Disk Image from Container

```yaml
- hosts: localhost
  roles:
    - role: osbuild
      vars:
        osbuild_build_bootc: true
        osbuild_bootc_build_disk_image: true  # Enable disk image build
        osbuild_bootc_image_type: "qcow2"     # or iso, raw
        osbuild_bootc_rootfs: "btrfs"
        osbuild_blueprint_name: "my-workstation"
```

**Output**:

- Container: `quay.io/syncopated/my-workstation:latest`
- Disk image: `/var/tmp/osbuild-images/bootc/qcow2/disk.qcow2`

### Base Image Options

| Base Image | Description | Desktop | Use Case |
| ------------ | ------------- | --------- | ---------- |
| `quay.io/fedora/fedora-bootc:43` | Fedora bootc base | None | Start from scratch, add your own |
| `ghcr.io/ublue-os/base-main:latest` | Universal Blue base | Minimal | Lightweight custom images |
| `ghcr.io/ublue-os/bluefin:stable` | Universal Blue Bluefin | GNOME | GNOME users, DX tools |
| `ghcr.io/ublue-os/aurora:stable` | Universal Blue Aurora | KDE Plasma | KDE users, DX tools |
| `ghcr.io/ublue-os/bazzite:stable` | Universal Blue Bazzite | GNOME/KDE | Gamers, Steam Deck |

### bootc vs Traditional ISO

What each mode produces:

| Feature | Traditional ISO | bootc Container |
| --------- | ---------------- | ----------------- |
| **Build time** | 30-90 minutes | 10-30 minutes |
| **Distribution** | ISO file | OCI registry |
| **Updates** | DNF package updates | Atomic image updates |
| **Rollback** | Manual snapshot | Built-in (`bootc rollback`) |
| **Customization** | Blueprint TOML | Containerfile + dnf5 |
| **Best for** | Physical install media | Atomic Desktop users |

### Package Installation: bootc vs Blueprint

**Traditional blueprint** (ISO):

```toml
[[packages]]
name = "nvidia-driver"
version = "*"
```

**bootc build.sh** (Container):

```bash
dnf5 install -y nvidia-driver
```

The role's `build.sh.j2` template automatically converts your blueprint's packages to `dnf5 install` commands.

### Configuration Variables

```yaml
# Enable bootc workflow
osbuild_build_bootc: true

# Container image name (without tag)
osbuild_bootc_image_name: "quay.io/syncopated/{{ osbuild_blueprint_name }}"

# Container image tag
osbuild_bootc_image_tag: "latest"

# bootc base image
osbuild_bootc_base_image: "quay.io/fedora/fedora-bootc:43"

# Build disk image from container (optional)
osbuild_bootc_build_disk_image: false

# Disk image type (qcow2, iso, raw)
osbuild_bootc_image_type: "qcow2"

# Root filesystem (btrfs, ext4, xfs)
osbuild_bootc_rootfs: "btrfs"

# Output directory
osbuild_bootc_output_dir: "{{ osbuild_output_dir }}/bootc"
```

### Advanced Example: Custom Silverblue with NVIDIA

```yaml
- hosts: localhost
  roles:
    - role: osbuild
      vars:
        # bootc settings
        osbuild_build_bootc: true
        osbuild_bootc_base_image: "quay.io/fedora/fedora-silverblue:43"
        osbuild_bootc_build_disk_image: true
        osbuild_bootc_image_type: "iso"

        # Features (same component set as the NVIDIA workstation builds)
        osbuild_blueprint_name: "silverblue-nvidia-custom"
        osbuild_blueprint_components: [base, gnome-desktop, sway, nvidia, development, containers-virt]
```

**This creates**:

1. Container image: `quay.io/syncopated/silverblue-nvidia-custom:latest`
2. Bootable ISO: `/var/tmp/osbuild-images/bootc/bootiso/install.iso`

**Install the ISO**. The installer ISO is self-contained and embeds the bootc container image payload, so the system is fully configured with your container image immediately upon installation without needing any post-install switch command.

### Testing bootc Images

**Test 1: Verify container builds**:

```bash
podman images | grep my-workstation
podman run --rm -it quay.io/syncopated/my-workstation:latest bash
```

**Test 2: Run in VM (QCOW2)**:

```bash
virt-install \
    --name bootc-test \
    --memory 8192 \
    --vcpus 4 \
    --disk /var/tmp/osbuild-images/bootc/qcow2/disk.qcow2 \
    --import \
    --os-variant fedora43 \
    --graphics spice
```

**Test 3: Install from ISO**:

```bash
# Flash to USB
sudo dd if=/var/tmp/osbuild-images/bootc/bootiso/install.iso \
        of=/dev/sdX bs=4M status=progress oflag=sync

# Or boot in VM
virt-install \
    --name bootc-installer \
    --memory 8192 \
    --vcpus 4 \
    --disk size=50 \
    --cdrom /var/tmp/osbuild-images/bootc/bootiso/install.iso \
    --os-variant fedora43
```

### Workflow Comparison

**Traditional ISO**:

```
Blueprint TOML → image-builder-cli → ISO file → Install → DNF updates
```

**bootc Container**:

```
Containerfile → Podman build → OCI image → bootc-image-builder → Disk/ISO
                                    ↓
                            Push to registry → Deploy via bootc switch
```

---

## Blueprint Customization

### Using Components (Recommended)

`osbuild_blueprint_components` selects component files; the role merges them with the frame into the blueprint (see [Composing a Blueprint from Components](#composing-a-blueprint-from-components)).

**Advantages**:

- Packages live in small reviewable files, one concern per file
- Each component brings the repositories its packages need
- `scripts/package_tracker.py` edits them safely

### Using Static Blueprints

For advanced customization, author your own blueprint TOML file — the
repository ships none (see [Static Blueprints](#static-blueprints)):

```bash
# Author a custom blueprint from scratch
vi my-custom-blueprint.toml
```

Then reference it in your playbook (the path is relative to the role's
`files/`; place your file there):

```yaml
vars:
  osbuild_static_blueprint_path: "fedora/43/x86_64/my-custom-blueprint.toml"
```

See [Blueprint Reference](https://osbuild.org/docs/user-guide/blueprint-reference/) for TOML syntax.

## Advanced Configuration

### Multiple Builds in Parallel

Run multiple builders simultaneously:

```yaml
# inventory
[builders]
builder1.example.com
builder2.example.com

# playbook
- hosts: builders
  strategy: free  # Parallel execution
  roles:
    - osbuild
```

### Custom Repository Sources

Repositories reach the build through the URL list the role depsolves
with, never through per-source TOML files:

- For a package that belongs to a component, add the repository URL to
  that component's `repo_urls` in
  `files/<distro>/<major>/<arch>/components/<name>.yml`. Every intent
  that selects the component depsolves against it.
- For a repository shared across components or targets, add an entry to
  the `osbuild_repo` dictionary in `vars/<Distro>.yml` (with `metalink`
  or `baseurl`) and list its key in `osbuild_sources` in your playbook.

```yaml
# playbooks/my-playbook.yml
vars:
  osbuild_sources:
    - rpmfusion-free
    - my-custom-repo
```

```yaml
# roles/osbuild/vars/Fedora.yml, osbuild_repo dictionary
my-custom-repo:
  baseurl: "https://example.com/repo"
```

An installed system that should keep using the repository also needs a
`[[customizations.repositories]]` entry (component fragment or frame),
which writes the `.repo` file into the image.

## Testing & Validation

### 1. Virtual Machine Testing (Recommended First)

```bash
# After build completes
virt-install \
  --name test-custom-iso \
  --memory 4096 \
  --vcpus 2 \
  --disk size=40 \
  --cdrom /var/tmp/osbuild-images/my-blueprint-fedora-43.iso \
  --os-variant fedora43 \
  --graphics spice
```

**Verification Steps**:

- Boot ISO in VM
- Verify Anaconda installer launches
- Check both GNOME and Sway sessions appear in GDM
- Install to virtual disk
- Test installed system

### 2. Physical Hardware Testing

```bash
# Flash to USB drive
sudo dd if=/var/tmp/osbuild-images/my-blueprint-fedora-43.iso \
        of=/dev/sdX \
        bs=4M \
        status=progress \
        oflag=sync
```

**NVIDIA Hardware Verification**:

```bash
# After installation and reboot
nvidia-smi  # Should show GPU info
podman run --device nvidia.com/gpu=all nvidia/cuda:12.3.2-base-ubuntu22.04 nvidia-smi
```

### 3. Manifest Inspection

```bash
# Mount ISO and query packages
sudo mkdir /mnt/iso
sudo mount -o loop /var/tmp/osbuild-images/my-blueprint.iso /mnt/iso
rpm -qa --dbpath /mnt/iso/var/lib/rpm | grep -i nvidia
sudo umount /mnt/iso
```

## Troubleshooting

### Build Fails with Dependency Errors

**Symptom**: Build fails with package resolution errors.

**Solutions**:

1. Verify extra repositories are accessible
2. Check repository GPG keys and URLs
3. Review package names for typos in blueprint
4. Ensure distro version matches repository versions

### NVIDIA Driver Not Loading After Boot

**Symptom**: `nvidia-smi` shows "No devices found"

**Solutions**:

1. Check if nouveau is blacklisted: `lsmod | grep nouveau` (should be empty)
2. Verify akmod compilation: `sudo akmods --force`
3. Check logs: `journalctl -xe | grep nvidia`
4. Ensure kernel-devel matches running kernel

### Build Timeout

**Symptom**: Build exceeds `osbuild_build_timeout`

**Solutions**:

1. Increase timeout: `osbuild_build_timeout: 21600`
2. Consider removing `intel-oneapi` from `osbuild_blueprint_components` for faster builds
3. Check network speed for repository downloads
4. Watch live progress in another terminal with `just watch` (see the root README's [Watching a Build](../../README.md#watching-a-build)), or check the console output

### Insufficient Disk Space

**Symptom**: Build fails with "No space left on device"

**Solutions**:

1. Check free space: `df -h /var/tmp/osbuild-images`
2. Clean old builds to free up space
3. Increase disk allocation to build host

### Common Error Messages

| Error | Cause | Solution |
| ------- | ------- | ---------- |
| `Failed to load source` | TOML syntax error | Validate TOML with `python3 -c "import tomli; tomli.load(open('file.toml'))"` |
| `GPG key retrieval failed` | Network/firewall issue | Check `gpgkeys` URL accessibility |
| `Package not found` | Typo or missing repo | Review package name and enabled sources |
| `Blueprint already exists` | Duplicate blueprint | Use unique names for your blueprints |

## Secure Boot Considerations

### NVIDIA Driver Compatibility

**Challenge**: NVIDIA akmod drivers are compiled locally on first boot, resulting in unsigned kernel modules that Secure Boot will reject.

**Options**:

1. **Disable Secure Boot** (easiest)
   - Enter BIOS/UEFI and disable Secure Boot
   - No MOK enrollment required
   - Simplest for development and testing systems

2. **Enroll MOK (Machine Owner Key)**
   - During first boot, akmod creates a signing key
   - Follow prompts to enroll MOK in UEFI
   - Requires physical access to the console
   - A different key per machine

3. **Pre-signed Drivers** (future enhancement)
   - Use RPM Fusion's pre-built kmod packages
   - Signed by RPM Fusion's trusted key
   - Not currently implemented in this role

### Documentation

The role automatically includes instructions in the first-boot Ansible playbook output. Users will see MOK enrollment prompts if Secure Boot is enabled.

## License

There is no root `LICENSE` file; licensing is declared per file by SPDX
header. This role's Ansible content and tooling carry
`SPDX-License-Identifier: MIT-0`; the Ruby gem `gems/osbuild_progress` is
MIT. The full statement, including the gemspec reference, is in the
[root README's License section](../../README.md#license).

## References

- [OSBuild Documentation](https://osbuild.org/docs/)
- [Blueprint Reference](https://osbuild.org/docs/user-guide/blueprint-reference/)
- [image-builder-cli](https://github.com/osbuild/image-builder)
- [Fedora Image Builder](https://osbuild.org/docs/hosted/fedora-console/)
- [NVIDIA Container Toolkit](https://docs.nvidia.com/datacenter/cloud-native/container-toolkit/)
- [Intel oneAPI Documentation](https://www.intel.com/content/www/us/en/developer/tools/oneapi/documentation.html)

## Contributing

Contributions welcome! Please open issues or pull requests on the project repository.






