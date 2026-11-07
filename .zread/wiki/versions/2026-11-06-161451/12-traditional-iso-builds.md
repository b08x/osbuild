This page explains how the **Syncopated OSBuild** system generates **unattended installer ISO images** from validated intents, enabling deterministic, reproducible workstation deployments. Traditional ISO builds are the primary method for creating bootable installation media that deploys a complete system with predefined configurations, users, disk layouts, and hardening profiles.

---

## **Architectural Overview**

The Traditional ISO Build process follows a **three-phase pipeline** that transforms a declarative intent into a bootable ISO image. The workflow is orchestrated by Ansible playbooks and roles, with the `image-builder` CLI as the core engine.

```mermaid
graph TD
    A[Intent Validation] --> B[Blueprint Generation]
    B --> C[Kickstart Injection]
    C --> D[ISO Assembly]
    D --> E[Build Execution]
    E --> F[Output ISO]

    subgraph Intent
        A1[schema/intent.schema.json]
        A2[profiles/<name>.yml]
    end

    subgraph Blueprint
        B1[Component Composition]
        B2[Static Blueprint]
        B3[Firstboot Files]
        B4[Hardening Profiles]
    end

    subgraph Kickstart
        C1[Locale/Keyboard/Timezone]
        C2[User Credentials]
        C3[Disk Layout]
        C4[Custom %pre/%post]
    end

    subgraph Execution
        D1[image-builder CLI]
        D2[Async Progress Tracking]
        D3[Build Script Generation]
    end

    A -->|Validates| A1
    B -->|Uses| B1
    B -->|Or| B2
    C -->|Includes| C1
    C -->|Includes| C2
    C -->|Includes| C3
    D -->|Runs| D1
    D -->|Tracks| D2
    E -->|Generates| D3
```

**Key Components:**
- **Intent Schema**: Defines the contract for build configurations (distro, components, hardening, disk, users, locale, remote logging).
- **Blueprint**: A TOML file consumed by `image-builder` that describes the target system.
- **Kickstart**: Anaconda installer directives for unattended installation.
- **Progress Tracking**: Real-time JSON Lines logging for build monitoring.

Sources: [playbooks/build.yml](playbooks/build.yml#L1-L93), [roles/osbuild/tasks/main.yml](roles/osbuild/tasks/main.yml#L1-L303)

---

## **Build Modes and Selection**

The system supports **three distinct build modes**, with Traditional ISO builds being the default for installer media. Mode selection is explicit and fails fast on invalid combinations.

| Mode | Description | Primary Use Case | Key Files |
|------|-------------|------------------|-----------|
| **`traditional_iso`** | Generates unattended installer ISOs via `image-builder` | Physical hardware, VMs with installer | `playbooks/build.yml`, `roles/osbuild/tasks/build.yml` |
| **`generate_only`** | Generates blueprint + build script without executing | CI/CD pipelines, offline builds | `roles/osbuild/templates/image-builder-build.sh.j2` |
| **`bootc_image`** | Builds container images for atomic updates | Edge deployments, bootc-based systems | `roles/osbuild/tasks/bootc.yml` |

**Mode Resolution Logic:**
```mermaid
flowchart TD
    A[Start] --> B{osbuild_build_bootc?}
    B -->|Yes| C[bootc_image]
    B -->|No| D{osbuild_only_generate?}
    D -->|Yes| E[generate_only]
    D -->|No| F[traditional_iso]
```

**Mode Selection File:**
- The `select_build_mode.yml` task resolves the mode based on input flags and validates the combination.
- Traditional ISO builds are triggered when `osbuild_build_bootc=false` and `osbuild_only_generate=false`.

Sources: [roles/osbuild/tasks/select_build_mode.yml](roles/osbuild/tasks/select_build_mode.yml#L1-L35), [roles/osbuild/tasks/main.yml](roles/osbuild/tasks/main.yml#L40-L50)

---

## **Intent-to-Blueprint Pipeline**

### **Phase 1: Intent Validation**
Every Traditional ISO build begins with **intent validation** against the JSON Schema. The schema enforces:
- Required fields: `distro`, `components`, `hardening`, `disk`, `users`, `locale`
- Type constraints (e.g., `disk.size_gib` must be a positive integer)
- Conditional requirements (e.g., `disk.encrypt` requires `disk.luks_passphrase`)

**Validation Flow:**
```mermaid
sequenceDiagram
    participant Playbook as playbooks/build.yml
    participant Role as osbuild role
    participant Schema as intent.schema.json

    Playbook->>Role: Include intent.yml tasks
    Role->>Schema: Validate intent
    alt Valid
        Schema-->>Role: Success
        Role->>Playbook: Proceed to build
    else Invalid
        Schema-->>Role: Error details
        Role->>Playbook: Fail with message
    end
```

**Schema Location:**
- [`schema/intent.schema.json`](schema/intent.schema.json)

Sources: [playbooks/build.yml](playbooks/build.yml#L20-L30), [schema/intent.schema.json](schema/intent.schema.json)

---

### **Phase 2: Blueprint Composition**
The blueprint is the **single source of truth** for `image-builder`. It is generated in one of two ways:

#### **Option A: Component-Based Composition**
- Components are YAML files in `files/<distro>/<major>/<arch>/components/<name>.yml`
- Each component defines:
  - `label`: Human-readable name
  - `packages`: List of RPMs to install
  - `repo_urls`: Extra repositories for `image-builder`
  - `services`: Systemd services to enable
  - `fragment`: TOML snippet appended to the blueprint
  - `flatpaks`: Flatpak apps for bootc builds
  - `openscap_unselected`: Hardening rule exclusions

**Component Example:**
```yaml
# files/fedora/44/x86_64/components/desktop.yml
label: "Desktop Environment"
packages:
  - "@gnome-desktop"
  - "@gnome-apps"
  - firefox
  - evolution
services:
  - gdm
```

**Composition Process:**
1. Load all selected components (`osbuild_blueprint_components`)
2. Merge their `packages`, `repo_urls`, and `services` into the blueprint template
3. Append component `fragment` TOML snippets
4. Inject firstboot files and hardening profiles

#### **Option B: Static Blueprint**
- A pre-defined TOML file can be used directly via `osbuild_static_blueprint_path`
- Bypasses component composition but still injects firstboot and hardening

**Blueprint Generation Files:**
- [`roles/osbuild/tasks/blueprint.yml`](roles/osbuild/tasks/blueprint.yml#L1-L414)
- [`roles/osbuild/templates/blueprint-components.toml.j2`](roles/osbuild/templates/blueprint-components.toml.j2)

Sources: [roles/osbuild/tasks/blueprint.yml](roles/osbuild/tasks/blueprint.yml#L1-L100), [roles/osbuild/defaults/main.yml](roles/osbuild/defaults/main.yml#L80-L120)

---

### **Phase 3: Kickstart Injection**
The **kickstart** file is the Anaconda installer's configuration for unattended installation. It is **injected into the blueprint** as a TOML literal string under `[customizations.installer.kickstart]`.

#### **Kickstart Structure**
| Section | Purpose | Template File |
|---------|---------|---------------|
| **Base** | Locale, keyboard, timezone, root password | [`kickstart.toml.j2`](roles/osbuild/templates/kickstart.toml.j2) |
| **Users** | User accounts, SSH keys, password hashes | [`credentials.yml`](roles/osbuild/tasks/credentials.yml) |
| **Disk Layout** | Partitioning, LVM, encryption | [`disk_layout.yml`](roles/osbuild/tasks/disk_layout.yml) |
| **Custom** | %pre/%post scripts, firstboot setup | [`syncopated.ks.j2`](roles/osbuild/templates/kickstart/syncopated.ks.j2) |

**Disk Layout Logic:**
- The `disk_layout.yml` task computes volume sizes based on `disk.size_gib`
- Supports **compliant** (CIS-aligned) and **default** layouts
- Generates `/tmp/syncopated-layout.env` and `/tmp/syncopated-layout.ks` during installation

**Example Disk Layout:**
```toml
# Generated by disk_layout.yml
part /boot --size=2048 --fstype=xfs --fsoptions="nodev,nosuid" --ondisk=@DISK@
part pv.00 --size=1 --grow --ondisk=@DISK@ --encrypted
volgroup vg00 pv.00
logvol / --vgname=vg00 --name=root --size=20480 --fstype=xfs
logvol /home --vgname=vg00 --name=home --size=10240 --fstype=xfs
logvol /var --vgname=vg00 --name=var --size=10240 --fstype=xfs
logvol /tmp --vgname=vg00 --name=tmp --size=5120 --fstype=xfs --fsoptions="nodev,nosuid,noexec"
```

**Kickstart Injection Process:**
1. Render `kickstart.toml.j2` with locale, users, and disk layout
2. Append `syncopated.ks.j2` for custom %pre/%post scripts
3. Embed the combined kickstart into the blueprint under `[customizations.installer.kickstart]`

Sources: [roles/osbuild/templates/kickstart.toml.j2](roles/osbuild/templates/kickstart.toml.j2#L1-L72), [roles/osbuild/templates/kickstart/syncopated.ks.j2](roles/osbuild/templates/kickstart/syncopated.ks.j2#L1-L203)

---

## **Build Execution**

### **Async Build with Progress Tracking**
The `osbuild_image_build` Ansible module (written in Ruby) executes `image-builder` asynchronously and streams progress to a JSON Lines file.

**Module Workflow:**
1. Construct the `image-builder build` command:
   ```bash
   image-builder build <image_type> \
     --distro <distro> \
     --blueprint <blueprint>.toml \
     --extra-repo <url1> \
     --extra-repo <url2> \
     --progress verbose
   ```
2. Parse `image-builder`'s stdout in real-time using `OsbuildProgress::Parser`
3. Write progress records to a JSON Lines file (`<blueprint>-<epoch>.progress.jsonl`)
4. Create a symlink `current.progress.jsonl` pointing to the latest file
5. Return structured results (status, image path, duration, exit code)

**Progress File Format:**
```json
{"phase":"org.osbuild.anaconda","message":"Starting Anaconda","timestamp":"2024-10-01T12:00:00Z","details":{"step":"1/10"}}
{"phase":"org.osbuild.packages","message":"Installing @core","timestamp":"2024-10-01T12:05:00Z","details":{"package":"@core","progress":50}}
```

**Progress Tracking Files:**
- [`roles/osbuild/library/osbuild_image_build`](roles/osbuild/library/osbuild_image_build#L1-L114)
- [`gems/osbuild_progress`](gems/osbuild_progress/)

Sources: [roles/osbuild/library/osbuild_image_build](roles/osbuild/library/osbuild_image_build#L1-L114), [roles/osbuild/tasks/build.yml](roles/osbuild/tasks/build.yml#L1-L195)

---

### **Build Script Generation (Generate-Only Mode)**
When `osbuild_only_generate=true`, the system generates a **standalone build script** instead of executing the build directly. This is useful for:
- CI/CD pipelines where build execution is separate
- Offline builds on air-gapped systems
- Debugging build configurations

**Generated Script Features:**
- **Repository Preflight**: Checks extra repos for consistency before building
- **Progress Parsing**: Pipes `image-builder` output through `osbuild-progress-parse`
- **Image Renaming**: Copies the final image to a deterministic filename
- **Permission Handling**: Ensures correct ownership and modes

**Script Template:**
```bash
#!/usr/bin/env bash
# Build <blueprint> (fedora-44 image-installer x86_64)
set -euo pipefail
umask 0022

# Preflight: Check extra repos
repo_preflight() { ... }

# Run image-builder with progress tracking
sudo image-builder build image-installer \
  --distro fedora-44 \
  --blueprint custom.toml \
  --extra-repo https://example.com/repo \
  --progress verbose 2>&1 | sudo osbuild-progress-parse --file "$progress" --link current.progress.jsonl

# Rename final image
sudo cp "$image" custom-<commit>.iso
```

**Script Generation Files:**
- [`roles/osbuild/templates/image-builder-build.sh.j2`](roles/osbuild/templates/image-builder-build.sh.j2#L1-L116)

Sources: [roles/osbuild/templates/image-builder-build.sh.j2](roles/osbuild/templates/image-builder-build.sh.j2#L1-L116), [roles/osbuild/tasks/main.yml](roles/osbuild/tasks/main.yml#L150-L180)

---

## **Disk Layout and Volume Sizing**

The disk layout is **computed at blueprint generation time** based on the intent's `disk` section. This ensures deterministic partitioning without runtime surprises.

### **Layout Modes**
| Mode | Description | Use Case |
|------|-------------|----------|
| **`compliant`** | CIS-aligned layout with strict mount options | Hardened systems |
| **`default`** | Standard layout with flexible sizing | General-purpose |

### **Volume Sizing Logic**
- **Input**: `disk.size_gib` (total disk size in GiB)
- **Output**: Volume sizes in MiB, computed as:
  - `/boot`: 2 GiB (fixed)
  - `/`: 20 GiB (fixed)
  - `/home`: 10 GiB (fixed) + remaining space
  - `/var`: 10 GiB (fixed)
  - `/tmp`: 5 GiB (fixed) or tmpfs (if `disk.tmp=tmpfs`)

**Example Calculation:**
```yaml
# Intent
disk:
  size_gib: 100
  layout: default
  encrypt: true
  tmp: tmpfs
```

**Resulting Layout:**
```toml
# In blueprint
part /boot --size=2048 --fstype=xfs --ondisk=@DISK@
part pv.00 --size=1 --grow --ondisk=@DISK@ --encrypted
volgroup vg00 pv.00
logvol / --vgname=vg00 --name=root --size=20480 --fstype=xfs
logvol /home --vgname=vg00 --name=home --size=67584 --fstype=xfs  # 100G - 2G - 20G - 10G - 5G
logvol /var --vgname=vg00 --name=var --size=10240 --fstype=xfs
```

**Disk Layout Files:**
- [`roles/osbuild/tasks/disk_layout.yml`](roles/osbuild/tasks/disk_layout.yml)
- [`roles/osbuild/filter_plugins/disk_layout.py`](roles/osbuild/filter_plugins/disk_layout.py)

Sources: [roles/osbuild/tasks/disk_layout.yml](roles/osbuild/tasks/disk_layout.yml), [roles/osbuild/filter_plugins/disk_layout.py](roles/osbuild/filter_plugins/disk_layout.py)

---

## **Firstboot Integration**

The **firstboot** system provides a **two-stage initialization** process for post-installation setup:
1. **Stage 1 (Machine)**: Runs on first boot (tty1) to configure the system
2. **Stage 2 (User)**: Runs on first login (XDG autostart) for user-specific setup

### **Firstboot Files**
| File | Purpose | Path |
|------|---------|------|
| `syncopated-firstboot` | Main splash script | `/usr/local/bin/` |
| `syncopated-firstboot-launcher` | XDG autostart launcher | `/etc/xdg/autostart/` |
| `syncopated-firstboot.sh` | tty1 hook | `/etc/profile.d/` |
| `syncopated-firstboot.desktop` | Autostart desktop entry | `/etc/xdg/autostart/` |
| `syncopated-path.sh` | PATH configuration | `/etc/profile.d/` |
| `syncopated-toolchains` | Toolchain setup | `/usr/local/bin/` |

### **Two-Stage Flow**
```mermaid
flowchart TD
    A[First Boot] --> B[tty1 Profile Hook]
    B --> C[Run syncopated-firstboot --stage 1]
    C --> D[Machine Setup: yadm clone, toolchains]
    D --> E[Create ~/.initial-firstboot]
    E --> F[Reboot or Login]

    F --> G[User Login]
    G --> H[XDG Autostart Launcher]
    H --> I[Run syncopated-firstboot --stage 2]
    I --> J[User Setup: dotfiles, SSH keys]
    J --> K[Create ~/.firstboot-stage2.done]
```

**Firstboot Injection:**
- Files are **embedded as TOML literal strings** in the blueprint
- Hardening assertions ensure:
  - No `'''` (TOML delimiter) in embedded files
  - Explicit `--stage 1`/`--stage 2` arguments
  - Correct marker files (`firstboot-stage2.done`, `.initial-firstboot`)

Sources: [roles/osbuild/tasks/blueprint.yml](roles/osbuild/tasks/blueprint.yml#L50-L200), [roles/osbuild/files/firstboot/](roles/osbuild/files/firstboot/)

---

## **Hardening and Compliance**

### **OpenSCAP Tailoring**
- **Profiles**: CIS, PCI-DSS, HIPAA
- **Tailoring**: Custom rule selections/exclusions via `openscap_unselected`
- **Integration**: OpenSCAP remediation is applied during installation

**Example:**
```yaml
# Component file
openscap_unselected:
  - content_rule_cis_1.1.1  # Disable specific CIS rule
  - content_rule_pci_2.1    # Disable PCI-DSS rule
```

**Hardening Files:**
- [`roles/osbuild/tasks/hardening.yml`](roles/osbuild/tasks/hardening.yml)
- [`roles/osbuild/templates/openscap-tailoring.json.j2`](roles/osbuild/templates/openscap-tailoring.json.j2)

### **Compliant Disk Layout**
- **`/tmp` as tmpfs**: Mounted with `nodev,nosuid,noexec,mode=1777`
- **Mount Options**: `/boot` and `/tmp` use `nodev,nosuid`
- **Encryption**: Full-disk encryption with LUKS (if `disk.encrypt=true`)

**Compliant Layout Example:**
```toml
part /boot --size=2048 --fstype=xfs --fsoptions="nodev,nosuid" --ondisk=@DISK@
part pv.00 --size=1 --grow --ondisk=@DISK@ --encrypted
volgroup vg00 pv.00
logvol / --vgname=vg00 --name=root --size=20480 --fstype=xfs
logvol /tmp --vgname=vg00 --name=tmp --size=5120 --fstype=xfs --fsoptions="nodev,nosuid,noexec"
```

Sources: [roles/osbuild/tasks/disk_layout.yml](roles/osbuild/tasks/disk_layout.yml), [roles/osbuild/templates/kickstart.toml.j2](roles/osbuild/templates/kickstart.toml.j2#L60-L70)

---

## **Build Host Requirements**

### **Supported Build Hosts**
| Distribution | Version | Notes |
|--------------|---------|-------|
| **Fedora** | 43+ | Primary development target |
| **AlmaLinux** | 10.2 | EL 10 support |
| **Rocky Linux** | 10.2 | EL 10 support |

**Verification:**
```yaml
# In playbooks/build.yml
- name: Verify build host is Fedora or an EL 10 distribution
  ansible.builtin.assert:
    that:
      - ansible_distribution == "Fedora" or
        (ansible_distribution in ["AlmaLinux", "Rocky"] and
         ansible_distribution_major_version == "10")
```

### **Required Packages**
| Package | Purpose |
|---------|---------|
| `osbuild` | Core build tooling |
| `image-builder` | ISO/VM image generation |
| `bash-completion` | CLI enhancements |
| `firewalld` | Firewall management |
| `openscap-scanner` | Compliance scanning |
| `scap-security-guide` | OpenSCAP content |
| `python3-tomli` | TOML parsing |

**Ruby Dependencies (for `osbuild_image_build` module):**
- `ruby`, `ruby-devel`, `rubygems`
- `rubygem-activemodel`, `rubygem-activesupport`, `rubygem-json`

Sources: [roles/osbuild/defaults/main.yml](roles/osbuild/defaults/main.yml#L130-L160), [playbooks/build.yml](playbooks/build.yml#L40-L50)

---

## **Execution Workflow**

### **Step-by-Step Process**
1. **Intent Validation**
   - Validate the intent against `intent.schema.json`
   - Fail fast on schema violations

2. **Fact Gathering**
   - Collect build host facts (distribution, version, etc.)
   - Verify build host compatibility

3. **Mode Resolution**
   - Determine build mode (`traditional_iso`, `generate_only`, `bootc_image`)
   - Fail on invalid combinations

4. **Component Loading**
   - Load all selected components
   - Merge their packages, repos, and services

5. **Blueprint Generation**
   - Render the blueprint from components or static file
   - Inject kickstart, firstboot files, and hardening profiles

6. **Build Execution**
   - Run `image-builder build` asynchronously
   - Track progress via JSON Lines
   - Handle success/failure with structured output

7. **Output**
   - Rename the final image to `<blueprint>-<commit>.iso`
   - Display build summary and verification steps

**Workflow Diagram:**
```mermaid
flowchart TD
    A[Start] --> B[Validate Intent]
    B --> C[Gather Facts]
    C --> D[Resolve Mode]
    D --> E[Load Components]
    E --> F[Generate Blueprint]
    F --> G[Execute Build]
    G --> H{Success?}
    H -->|Yes| I[Rename Image]
    H -->|No| J[Capture Logs]
    I --> K[Display Summary]
    J --> K
```

Sources: [playbooks/build.yml](playbooks/build.yml#L1-L93), [roles/osbuild/tasks/main.yml](roles/osbuild/tasks/main.yml#L1-L303)

---

## **Configuration Options**

### **Key Variables**
| Variable | Default | Description |
|----------|---------|-------------|
| `osbuild_blueprint_name` | `custom` | Name for the blueprint and output files |
| `osbuild_distro` | `fedora-43` | Target distribution (e.g., `fedora-44`, `almalinux-10.2`) |
| `osbuild_image_type` | `minimal-installer` (Fedora), `image-installer` (EL) | Image type for `image-builder` |
| `osbuild_arch` | `x86_64` | Target architecture |
| `osbuild_only_generate` | `true` | Generate blueprint + script without building |
| `osbuild_build_bootc` | `false` | Build bootc container image instead of ISO |
| `osbuild_output_dir` | `/var/tmp/osbuild-images` | Directory for output files |
| `osbuild_build_timeout` | `14400` | Build timeout in seconds (4 hours) |
| `osbuild_progress_interval` | `30` | Seconds between progress updates |

### **Disk Configuration**
| Variable | Default | Description |
|----------|---------|-------------|
| `osbuild_disk_size_gib` | (required) | Total disk size in GiB |
| `osbuild_disk_encrypt` | `false` | Enable LUKS full-disk encryption |
| `osbuild_disk_layout` | `default` | Layout mode (`default` or `compliant`) |
| `osbuild_disk_tmp` | `partition` | `/tmp` as `partition` or `tmpfs` |
| `osbuild_kickstart_countdown` | `30` | Seconds for disk selection countdown |

### **User Configuration**
| Variable | Default | Description |
|----------|---------|-------------|
| `osbuild_users` | `[]` | List of user accounts to create |
| `osbuild_root_enabled` | `false` | Enable root account with password |
| `osbuild_kickstart_mode` | `text` | Installer mode (`text`, `cmdline`, `graphical`) |

Sources: [roles/osbuild/defaults/main.yml](roles/osbuild/defaults/main.yml#L1-L658)

---

## **Progress Monitoring**

### **Live Progress Viewer**
The system includes a **TUI (Text User Interface)** for monitoring build progress in real-time. Use the `just watch` command to launch the viewer:

```bash
just watch
```

**Features:**
- Real-time progress updates
- Phase tracking (Anaconda, packages, etc.)
- Estimated time remaining
- Color-coded status

**Progress Files:**
- `<blueprint>-<epoch>.progress.jsonl`: Raw JSON Lines progress
- `current.progress.jsonl`: Symlink to the latest progress file

**Progress Viewer Files:**
- [`bin/osbuild-progress`](bin/osbuild-progress)
- [`gems/osbuild_progress`](gems/osbuild_progress/)

Sources: [bin/osbuild-progress](bin/osbuild-progress), [gems/osbuild_progress/](gems/osbuild_progress/)

---

## **Troubleshooting**

### **Common Issues**
| Issue | Cause | Solution |
|-------|-------|----------|
| **Build fails with "no installable disk found"** | No valid disk detected during installation | Ensure the target system has a disk that meets the size requirements (`disk.size_gib`) |
| **Kickstart syntax error** | Invalid TOML or kickstart syntax | Validate the blueprint with `image-builder validate` |
| **Repository preflight failure** | Extra repo has missing files | Run `SKIP_REPO_PREFLIGHT=1` to bypass or fix the repo |
| **Progress file not updating** | Permission issues or `osbuild-progress` not installed | Ensure `osbuild-progress` gem is installed and permissions are correct |
| **Image not found after build** | `image-builder` output directory mismatch | Check `osbuild_output_dir` and verify the image was generated |

### **Debugging Commands**
```bash
# Validate blueprint
image-builder validate <blueprint>.toml

# Check image-builder version
image-builder --version

# List supported distros/image types
image-builder list

# Monitor build progress
tail -f /var/tmp/osbuild-images/current.progress.jsonl

# Check build logs
journalctl -u osbuild-<blueprint> -f
```

Sources: [roles/osbuild/tasks/build.yml](roles/osbuild/tasks/build.yml#L100-L150), [roles/osbuild/templates/image-builder-build.sh.j2](roles/osbuild/templates/image-builder-build.sh.j2#L50-L80)

---

## **Example: Building a Fedora 44 Workstation ISO**

### **Step 1: Create an Intent**
```yaml
# profiles/fedora44-workstation.yml
---
osbuild_blueprint_name: "fedora44-workstation"
osbuild_distro: "fedora-44"
osbuild_image_type: "minimal-installer"
osbuild_arch: "x86_64"
osbuild_blueprint_components:
  - base
  - gnome-desktop
  - development
  - containers-virt
  - cockpit
osbuild_disk:
  size_gib: 100
  layout: compliant
  encrypt: true
  tmp: tmpfs
osbuild_users:
  - name: developer
    gecos: "Developer User"
    groups: ["wheel", "docker"]
    password: "changeme"  # Will be hashed
osbuild_locale: "en_US.UTF-8"
osbuild_keyboard: "us"
osbuild_timezone: "America/New_York"
osbuild_hardening: "cis"
osbuild_firstboot_enabled: true
osbuild_flathub_enabled: true
```

### **Step 2: Run the Build**
```bash
# Generate blueprint + build script
ansible-playbook playbooks/build.yml -e @profiles/fedora44-workstation.yml

# Or build directly
ansible-playbook playbooks/build.yml -e @profiles/fedora44-workstation.yml -e osbuild_only_generate=false
```

### **Step 3: Monitor Progress**
```bash
just watch
```

### **Step 4: Verify Output**
```bash
ls -lh /var/tmp/osbuild-images/fedora44-workstation-*.iso
sha256sum /var/tmp/osbuild-images/fedora44-workstation-*.iso
```

Sources: [playbooks/build.yml](playbooks/build.yml#L1-L93), [profiles/](profiles/)

---
---
## **Next Steps**

- **For bootc container builds**: See [Bootc Container Image Builds](13-bootc-container-image-builds)
- **For component management**: See [Component-Based Blueprint Composition](9-component-based-blueprint-composition)
- **For disk layout customization**: See [Disk Layout and Volume Sizing Logic](11-disk-layout-and-volume-sizing-logic)
- **For progress monitoring**: See [Live Build Progress Viewer (TUI)](15-live-build-progress-viewer-tui)