This page documents the **two-stage first-login convergence system** for Syncopated OSBuild images, focusing on the **splash screen**, **Ansible-Pull integration**, and **deterministic toolchain setup** that execute during the first user login. The system is designed to ensure **idempotent**, **user-driven** post-installation configuration while maintaining **security boundaries** (no root escalation on hot paths) and **auditability** (marker-based state tracking).

---

## Architecture Overview

The firstboot system implements a **two-stage workflow** triggered by distinct login contexts:

1. **Stage 1 (Console Login)**: Executes on the first **local console login (tty1)** for non-root users. It performs system updates, toolchain setup, and **Ansible-Pull convergence** if configured.
2. **Stage 2 (Graphical Login)**: Executes on the first **graphical desktop login** (via XDG autostart). It offers **yadm dotfiles bootstrap** and completes user-specific setup.

### Component Interaction Diagram

```mermaid
graph TD
    A[/etc/profile.d/syncopated-firstboot.sh] -->|tty1 + !MACHINE_MARKER| B[syncopated-firstboot --stage 1]
    B --> C[wait_for_network]
    C --> D[update_system: sudo dnf upgrade]
    D --> E[setup_toolchains: syncopated-toolchains]
    E --> F[run_ansible_pull: sudo ansible-pull]
    F --> G[verify_pull_marker: ~/.initial-firstboot]
    G --> H[set_graphical_target]
    H --> I[offer_reboot]

    J[/etc/xdg/autostart/syncopated-firstboot.desktop] -->|Graphical Login + !STAGE2_MARKER| K[syncopated-firstboot-launcher]
    K --> L[Terminal: syncopated-firstboot --stage 2]
    L --> M[install_yadm]
    M --> N[yadm clone --bootstrap $DOTFILES_URL]
    N --> O[write_stage2_marker: ~/.local/state/syncopated/firstboot-stage2.done]
```

### Key Files and Their Roles

| **File** | **Purpose** | **Trigger** | **Privileges** |
|----------|------------|-------------|----------------|
| [`syncopated-firstboot.sh`](roles/osbuild/files/firstboot/syncopated-firstboot.sh) | TTY1 profile hook: detects stage 1 eligibility and invokes the splash. | Sourced by `/etc/profile` on login. | User (non-root). |
| [`syncopated-firstboot`](roles/osbuild/files/firstboot/syncopated-firstboot) | Main splash script: orchestrates stages 1 and 2, including Ansible-Pull and yadm. | Called by hook or launcher. | User (non-root). |
| [`syncopated-firstboot-launcher`](roles/osbuild/files/firstboot/syncopated-firstboot-launcher) | XDG autostart entry: opens a terminal for stage 2. | Graphical login. | User (non-root). |
| [`syncopated-firstboot.desktop`](roles/osbuild/files/firstboot/syncopated-firstboot.desktop) | Autostart descriptor for the launcher. | XDG autostart. | User (non-root). |
| [`ansible-pull.conf.j2`](roles/osbuild/templates/ansible-pull.conf.j2) | Template for Ansible-Pull configuration (repo + args). | Injected into blueprint. | Root (file ownership). |
| [`syncopated-path.sh`](roles/osbuild/files/firstboot/syncopated-path.sh) | Deterministic `PATH` setup for user shells. | Sourced by `/etc/profile`. | User (non-root). |
| [`syncopated-toolchains`](roles/osbuild/files/firstboot/syncopated-toolchains) | Ruby (rbenv), Python (uv), and Bun environment setup. | Called by stage 1. | User (non-root). |

Sources: [syncopated-firstboot.sh](roles/osbuild/files/firstboot/syncopated-firstboot.sh#L1-L51), [syncopated-firstboot](roles/osbuild/files/firstboot/syncopated-firstboot#L1-L48), [syncopated-firstboot-launcher](roles/osbuild/files/firstboot/syncopated-firstboot-launcher#L1-L37), [ansible-pull.conf.j2](roles/osbuild/templates/ansible-pull.conf.j2#L1-L5)

---

## Stage 1: Console Login Workflow

### Trigger Conditions
Stage 1 activates **only if all of the following are true**:
1. The login is **interactive** (`$- == *i*`).
2. The session is **not SSH** (`SSH_CONNECTION`, `SSH_TTY`, `SSH_CLIENT` are unset).
3. The user is **not root** (`EUID != 0`).
4. The session is on **tty1** (`tty == /dev/tty1`).
5. The **machine pull marker** (`~/.initial-firstboot`) **does not exist**.

Sources: [syncopated-firstboot.sh](roles/osbuild/files/firstboot/syncopated-firstboot.sh#L10-L36)

### Step Execution Flow
Stage 1 executes the following steps in order, with **visual progress tracking** via a TUI splash screen:

1. **Network Wait**: Blocks until the network is online (`nm-online -q -t 30`).
2. **System Update**: Runs `sudo dnf -y upgrade --refresh`. If updates are installed, sets `UPDATES_INSTALLED=1`.
3. **Toolchain Setup**: Calls [`syncopated-toolchains`](roles/osbuild/files/firstboot/syncopated-toolchains) to configure:
   - **Ruby**: Installs via `rbenv` (default: **4.0.4**).
   - **Python**: Installs via `uv` (default: **Python 3.14**).
   - **Bun**: Installs via `bun.sh`.
4. **Ansible-Pull**: If [`/etc/syncopated-ansible-pull.conf`](roles/osbuild/templates/ansible-pull.conf.j2) exists, runs:
   ```bash
   sudo ansible-pull -U "$ANSIBLE_PULL_REPO" "${ANSIBLE_PULL_ARGS[@]}"
   ```
   On success, sets `PULL_SUCCEEDED=1`.
5. **Pull Marker Verification**: Checks for the **machine pull marker** (`~/.initial-firstboot`). If missing after a successful pull, warns of a **partial tag run**.
6. **Graphical Target**: Sets `graphical.target` as the default boot target if a display manager (GDM, LightDM, SDDM) is installed.
7. **Reboot Offer**: If updates were installed, prompts the user to reboot.
8. **Tool Check**: Displays the status of **predefined tools** (e.g., `git`, `yadm`, `gum`, `ansible`, `podman`).

Sources: [syncopated-firstboot](roles/osbuild/files/firstboot/syncopated-firstboot#L68-L73), [syncopated-firstboot](roles/osbuild/files/firstboot/syncopated-firstboot#L415-L535), [syncopated-toolchains](roles/osbuild/files/firstboot/syncopated-toolchains#L1-L185)

### Ansible-Pull Configuration
The Ansible-Pull integration is **templated** into the blueprint via [`ansible-pull.conf.j2`](roles/osbuild/templates/ansible-pull.conf.j2). The configuration file (`/etc/syncopated-ansible-pull.conf`) defines:
- `ANSIBLE_PULL_REPO`: The Git repository URL (default: `https://gitlab.com/syncopatedX/workstation.git`).
- `ANSIBLE_PULL_ARGS`: Arguments passed to `ansible-pull` (default: `["-C", "development", "-i", "localhost,", "local.yml", "-e", "desktop_ui_environment=none"]`).

**Activation Conditions**:
- `osbuild_firstboot_enabled: true` (default).
- `osbuild_ansible_pull_repo` is non-empty.
- `osbuild_ansible_pull_args` is non-empty.

Sources: [defaults/main.yml](roles/osbuild/defaults/main.yml#L381-L397), [ansible-pull.conf.j2](roles/osbuild/templates/ansible-pull.conf.j2#L1-L5)

### Marker System
| **Marker** | **Path** | **Purpose** | **Written By** |
|------------|----------|-------------|----------------|
| Machine Pull Marker | `~/.initial-firstboot` | Gates stage 1 re-execution. | Workstation Ansible playbook (after full-tag run). |
| Stage 2 Marker | `$XDG_STATE_HOME/syncopated/firstboot-stage2.done` | Gates stage 2 re-execution. | `syncopated-firstboot` (after yadm bootstrap). |
| Legacy Marker | `$XDG_STATE_HOME/syncopated/firstboot.done` | Backward compatibility. | Single-stage splash (deprecated). |

Sources: [syncopated-firstboot](roles/osbuild/files/firstboot/syncopated-firstboot#L22-L37), [syncopated-firstboot](roles/osbuild/files/firstboot/syncopated-firstboot#L339-L345)

---

## Stage 2: Graphical Login Workflow

### Trigger Conditions
Stage 2 activates **only if all of the following are true**:
1. The login is **graphical** (`DISPLAY` or `WAYLAND_DISPLAY` is set).
2. The **stage 2 marker** (`firstboot-stage2.done`) **does not exist**.
3. The **legacy marker** (`firstboot.done`) **does not exist**.

### Step Execution Flow
1. **Yadm Installation**: If `yadm` is not on `PATH`, downloads it to `~/.local/bin/yadm` from the default URL (`https://github.com/yadm-dev/yadm/raw/master/yadm`).
2. **Dotfiles Bootstrap**: Prompts the user to:
   - **Run yadm setup now**: Executes `yadm clone --bootstrap $DOTFILES_URL` (default: `https://github.com/b08x/dots.git`).
   - **Show commands**: Displays the bootstrap command without executing it.
   - **Skip for this machine**: Writes a **declined marker** (`firstboot-stage2.done` with content `declined <timestamp>`).
3. **Marker Writing**: On success or skip, writes the **stage 2 marker** to silence future triggers.

Sources: [syncopated-firstboot](roles/osbuild/files/firstboot/syncopated-firstboot#L677-L711), [syncopated-firstboot-launcher](roles/osbuild/files/firstboot/syncopated-firstboot-launcher#L1-L37)

### Terminal Emulator Support
The launcher (`syncopated-firstboot-launcher`) attempts to open stage 2 in a terminal emulator, trying the following in order:
- `xdg-terminal-exec`
- `ptyxis`
- `kgx`
- `gnome-terminal`
- `kitty`
- `foot`
- `alacritty`
- `xterm`

If no terminal is found, it prints an error message and exits.

Sources: [syncopated-firstboot-launcher](roles/osbuild/files/firstboot/syncopated-firstboot-launcher#L24-L36)

---

## Visual Elements

### Splash Screen
The splash screen features:
- **ASCII Art**: A colored logo (violet mark + ember wordmark) with **dim tones** for specific glyphs.
- **Animated Reveal**: The art is revealed row-by-row with a **30ms delay per row** (skipped if `SYNCOPATED_NO_ANIM=1`).
- **Pulsing Prompt**: A "press enter to begin" prompt pulses between **ember** and **ember dim** colors until the user presses Enter.
- **Terminal Adaptivity**: Falls back to uncolored art if the terminal is not a TTY or lacks color support.

Sources: [syncopated-firstboot](roles/osbuild/files/firstboot/syncopated-firstboot#L98-L266)

### Progress Tracking
- **Step States**: Each step is displayed with an icon (`✓` for success, `✗` for failure, `-` for skipped, `·` for pending).
- **Section Titles**: Steps are grouped under sections (e.g., "System" for stage 1, "Yadm" for stage 2).
- **Gum Integration**: Uses [`gum`](https://github.com/charmbracelet/gum) for styled prompts and borders if available.

Sources: [syncopated-firstboot](roles/osbuild/files/firstboot/syncopated-firstboot#L283-L308)

---

## Configuration and Customization

### Blueprint Injection
The firstboot files are **injected into the blueprint** via [`firstboot-files.toml.j2`](roles/osbuild/templates/firstboot-files.toml.j2), which:
1. Embeds all files from `roles/osbuild/files/firstboot/` as **TOML literal strings** in the blueprint.
2. Includes the **Ansible-Pull configuration** (`/etc/syncopated-ansible-pull.conf`) if enabled.
3. Includes the **user configuration** (`/etc/syncopated-user.conf`) if users are defined.

Sources: [firstboot-files.toml.j2](roles/osbuild/templates/firstboot-files.toml.j2#L1-L28), [blueprint.yml](roles/osbuild/tasks/blueprint.yml#L33-L96)

### Override Variables
The following variables can be overridden in **profiles** or **playbook extra vars**:

| **Variable** | **Default** | **Purpose** |
|--------------|-------------|-------------|
| `osbuild_firstboot_enabled` | `true` | Enable/disable firstboot injection. |
| `osbuild_ansible_pull_repo` | `https://gitlab.com/syncopatedX/workstation.git` | Ansible-Pull repository URL. |
| `osbuild_ansible_pull_args` | `["-C", "development", "-i", "localhost,", "local.yml", "-e", "desktop_ui_environment=none"]` | Arguments for `ansible-pull`. |
| `SYNCOPATED_FIRSTBOOT_MACHINE_MARKER` | `~/.initial-firstboot` | Path to the machine pull marker. |
| `SYNCOPATED_STAGE2_MARKER` | `$XDG_STATE_HOME/syncopated/firstboot-stage2.done` | Path to the stage 2 marker. |
| `SYNCOPATED_DOTFILES_URL` | `https://github.com/b08x/dots.git` | Default dotfiles repository. |
| `SYNCOPATED_YADM_URL` | `https://github.com/yadm-dev/yadm/raw/master/yadm` | Yadm download URL. |

Sources: [defaults/main.yml](roles/osbuild/defaults/main.yml#L370-L397), [syncopated-firstboot](roles/osbuild/files/firstboot/syncopated-firstboot#L50-L61)

### Hardening Assertions
The role enforces **contractual guarantees** via assertions in [`blueprint.yml`](roles/osbuild/tasks/blueprint.yml):
1. **Two-Stage Contract**: The splash script must reference:
   - `firstboot-stage2.done` (stage 2 marker).
   - `--stage` argument.
   - `yadm clone --bootstrap`.
   - `SYNCOPATED_FIRSTBOOT_MACHINE_MARKER`.
   - `.initial-firstboot` (never `/root/.initial-firstboot`).
2. **TTY1 Hook Contract**: The profile hook must:
   - Pass `--stage 1` explicitly.
   - Gate on `SYNCOPATED_FIRSTBOOT_MACHINE_MARKER`.
3. **XDG Launcher Contract**: The launcher must:
   - Pass `--stage 2` explicitly.
   - Gate on `firstboot-stage2.done`.
4. **Toolchain Contract**: The splash must call `syncopated-toolchains` via `setup_toolchains`.

Sources: [blueprint.yml](roles/osbuild/tasks/blueprint.yml#L124-L195)

---

## Testing and Validation

### BATS Tests
The firstboot system includes **BATS tests** for:
- **File Injection**: Verifies all firstboot files are embedded in the blueprint.
- **Marker Logic**: Tests stage 1 and stage 2 gating.
- **Ansible-Pull Configuration**: Validates the templated configuration.

Sources: [validate_firstboot_injection.yml](roles/osbuild/tests/validate_firstboot_injection.yml)

### Manual Verification
To test the firstboot workflow:
1. **Build an Image**:
   ```bash
   just build
   ```
2. **Boot the Image** in a VM or on hardware.
3. **Log in to tty1** (console) to trigger **stage 1**.
4. **Log in to a graphical session** to trigger **stage 2**.

---

## Next Steps

- **Build Modes**: Learn how firstboot integrates with **Traditional ISO Builds** and **Bootc Container Image Builds** in [Traditional ISO Builds](12-traditional-iso-builds) and [Bootc Container Image Builds](13-bootc-container-image-builds).
- **Progress Monitoring**: Explore the **Live Build Progress Viewer (TUI)** in [Live Build Progress Viewer (TUI)](15-live-build-progress-viewer-tui).
- **Hardening**: Understand how **OpenSCAP Hardening Profiles** are applied in [OpenSCAP Hardening Profiles (CIS, PCI-DSS, HIPAA)](10-openscap-hardening-profiles-cis-pci-dss-hipaa).