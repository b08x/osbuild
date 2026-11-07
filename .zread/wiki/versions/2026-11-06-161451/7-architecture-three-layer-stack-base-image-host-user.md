This document explains the **three-layer architectural pattern** that underpins the OSBuild image construction system: **Base Image**, **Host Layer**, and **User Layer**. This separation of concerns enables deterministic builds, atomic updates, and clear boundaries between vendor defaults, system configuration, and user customization.

---

## Architectural Overview

The OSBuild system implements a **stratified architecture** where each layer has distinct responsibilities, immutability characteristics, and update mechanisms. This pattern is most explicitly realized in the **bootc container image builds**, while traditional ISO builds maintain a compatible conceptual model.

```mermaid
graph TD
    %% Three-Layer Stack Architecture
    A[User Layer\n/etc, /home, /var\nMutable, Runtime] -->|Overrides| B[Host Layer\n/usr/etc, /usr/lib/systemd\nImmutable, Build-Time]
    B -->|Compiled From| C[Base Image\n/usr, /opt\nImmutable, Vendor]
    
    D[User Customization\n(yadm, ansible-pull)] -->|Applies To| A
    E[Host Configuration\n(Ansible Role Inversion)] -->|Compiles To| B
    F[Component Selection\n(Blueprint Composition)] -->|Defines| C
    
    style A fill:#f9f,stroke:#333
    style B fill:#bbf,stroke:#333
    style C fill:#9f9,stroke:#333
```

**Core Principle**: The architecture inverts traditional Ansible patterns by running configuration management **at build time** rather than post-deployment, compiling host-level defaults into immutable layers while preserving user-level mutability.

Sources: [roles/osbuild/README.md#L50-L120](roles/osbuild/README.md#L50-L120), [roles/osbuild/templates/Containerfile.bootc.j2#L1-L50](roles/osbuild/templates/Containerfile.bootc.j2#L1-L50)

---

## Layer 1: Base Image (Vendor Foundation)

The **Base Image** layer represents the immutable foundation provided by the distribution vendor, containing the operating system's core packages, kernel, and default configurations. This layer is **never modified** during the build process.

### Characteristics
| Attribute | Value |
|-----------|-------|
| **Mutability** | Immutable |
| **Update Mechanism** | Vendor package updates (DNF) |
| **Location** | `/usr` (excluding `/usr/etc`, `/usr/lib/systemd`) |
| **Source** | Distribution repositories (Fedora, AlmaLinux, Rocky) |
| **Build Time** | Pre-build (vendor-provided) |

### Implementation Evidence
The base image is specified in bootc builds via the `osbuild_bootc_base_image` variable, which references official distribution container images:
```yaml
osbuild_bootc_base_image: "quay.io/fedora/fedora-bootc:43"
```
Sources: [playbooks/osbuild.yml#L60-L65](playbooks/osbuild.yml#L60-L65), [roles/osbuild/tasks/bootc.yml#L1-L20](roles/osbuild/tasks/bootc.yml#L1-L20)

### Component Composition
The base image is extended through **component files** that define package sets without modifying the vendor layer. Components are YAML files in:
```
roles/osbuild/files/<distro>/<major>/<arch>/components/<name>.yml
```
Each component declares:
- `packages`: RPM packages to include
- `repo_urls`: Additional repositories for dependency resolution
- `services`: Systemd services to enable
- `kernel_args`: Kernel command-line parameters
- `fragment`: TOML snippets for blueprint customization

Sources: [roles/osbuild/files/fedora/44/x86_64/components/base.yml#L1-L50](roles/osbuild/files/fedora/44/x86_64/components/base.yml#L1-L50), [roles/osbuild/defaults/main.yml#L180-L210](roles/osbuild/defaults/main.yml#L180-L210)

---

## Layer 2: Host Layer (Build-Time Configuration)

The **Host Layer** contains **build-time compiled configurations** that override vendor defaults while remaining immutable at runtime. This is the **Ansible Role Inversion** layer, where Ansible runs **during image construction** rather than post-deployment.

### Characteristics
| Attribute | Value |
|-----------|-------|
| **Mutability** | Immutable (at runtime) |
| **Update Mechanism** | Image rebuild (bootc switch) |
| **Location** | `/usr/etc`, `/usr/lib/systemd` |
| **Source** | Ansible playbooks, templates, component fragments |
| **Build Time** | Image build phase |

### Ansible Role Inversion Pattern
The traditional Ansible pattern applies configuration to a finished system post-deployment. The inverted pattern **compiles configuration into the image**:

```mermaid
graph LR
    %% Traditional vs Inverted Pattern
    subgraph Traditional
        A1[Deploy Image] --> B1[Run Ansible\nPost-Deployment] --> C1[Modify /etc\nMutable]
    end
    
    subgraph Inverted (This Architecture)
        A2[Build Container] --> B2[Run Ansible\nBuild-Time] --> C2[Compile /usr/etc\nImmutable]
    end
    
    style Traditional fill:#fdd,stroke:#333
    style Inverted fill:#dfd,stroke:#333
```

**Key Files**:
- `/usr/etc/` — Vendor defaults compiled from Ansible (immutable)
- `/usr/lib/systemd/system/` — Vendor systemd units (immutable)
- `/usr/lib/image-builder/bootc/` — Image-builder configuration

Sources: [roles/osbuild/README.md#L60-L100](roles/osbuild/README.md#L60-L100), [roles/osbuild/templates/Containerfile.bootc.j2#L30-L70](roles/osbuild/templates/Containerfile.bootc.j2#L30-L70)

### Build Process
The host layer is constructed through a **multi-stage Docker build** in bootc mode:

1. **Stage 1 (ctx)**: Build context with scripts and playbooks
2. **Stage 2 (ansible-builder)**: Installs ansible-core, runs playbooks to compile `/usr/etc`
3. **Stage 3 (main)**: Copies compiled configurations from ansible-builder stage

```dockerfile
# Stage 2: Ansible build environment
FROM {{ osbuild_bootc_base_image }} AS ansible-builder
RUN dnf5 install -y --nodocs ansible-core
COPY --from=ctx /build.yml /tmp/ansible/build.yml
RUN cd /tmp/ansible && ansible-playbook build.yml

# Stage 3: Main runtime image
FROM {{ osbuild_bootc_base_image }}
COPY --from=ansible-builder /usr/etc /usr/etc
COPY --from=ansible-builder /usr/lib/systemd /usr/lib/systemd
```

Sources: [roles/osbuild/templates/Containerfile.bootc.j2#L15-L50](roles/osbuild/templates/Containerfile.bootc.j2#L15-L50)

### Blueprint Composition
The host layer configuration is defined in **TOML blueprints** that combine:
- **Static frame**: Non-composable settings (timezone, locale, firewall)
- **Component fragments**: Merged from selected component files
- **OpenSCAP tailoring**: Security compliance profiles

```toml
# Static frame (workstation.toml)
[customizations.timezone]
timezone = "America/New_York"

# Component fragment (injected from components)
[customizations.services]
enabled = ["sshd", "NetworkManager", "firewalld"]
```

Sources: [roles/osbuild/files/fedora/44/x86_64/frames/workstation.toml#L1-L50](roles/osbuild/files/fedora/44/x86_64/frames/workstation.toml#L1-L50), [roles/osbuild/templates/blueprint-components.toml.j2#L1-L50](roles/osbuild/templates/blueprint-components.toml.j2#L1-L50)

---

## Layer 3: User Layer (Runtime Customization)

The **User Layer** contains runtime-mutable configurations and user-specific customizations. This layer persists across atomic updates and provides the primary interface for end-user customization.

### Characteristics
| Attribute | Value |
|-----------|-------|
| **Mutability** | Mutable |
| **Update Mechanism** | User modification, yadm, ansible-pull |
| **Location** | `/etc`, `/home`, `/var` |
| **Source** | User actions, firstboot scripts, ansible-pull |
| **Build Time** | Runtime (post-deployment) |

### Firstboot Automation
The system implements a **two-stage first-login convergence** process:

1. **Stage 1 (Console Login)**:
   - Triggered by `/etc/profile.d/syncopated-firstboot.sh`
   - Runs system convergence: DNF updates, toolchain setup (rbenv, uv, pipx)
   - Executes `ansible-pull` if configured
   - Writes machine-level marker: `~/.initial-firstboot`

2. **Stage 2 (Graphical Login)**:
   - Triggered by XDG autostart: `/etc/xdg/autostart/syncopated-firstboot.desktop`
   - Offers yadm dotfiles bootstrap: `yadm clone --bootstrap $DOTFILES_URL`
   - Writes per-user marker: `$STATE_DIR/firstboot-stage2.done`

**Marker Files**:
| Marker | Location | Purpose |
|--------|----------|---------|
| `SYNCOPATED_FIRSTBOOT_MACHINE_MARKER` | `~/.initial-firstboot` | Gates stage 1 re-execution |
| `SYNCOPATED_STAGE2_MARKER` | `$STATE_DIR/firstboot-stage2.done` | Gates stage 2 autostart |
| `firstboot.done` | Legacy | Read for backward compatibility |

Sources: [roles/osbuild/files/firstboot/syncopated-firstboot#L1-L50](roles/osbuild/files/firstboot/syncopated-firstboot#L1-L50), [roles/osbuild/tasks/blueprint.yml#L40-L100](roles/osbuild/tasks/blueprint.yml#L40-L100)

### Runtime Merge Behavior
At boot time, systemd merges the immutable and mutable layers:

```mermaid
graph TD
    %% Runtime Merge
    A[/usr/etc\nVendor Defaults\nImmutable] -->|Underlies| B[/etc\nLocal Overrides\nMutable]
    C[Vendor Systemd Units\n/usr/lib/systemd] -->|Underlies| D[Local Systemd Units\n/etc/systemd\nMutable]
    
    B -->|Runtime| E[Effective Configuration]
    D -->|Runtime| E
    
    style A fill:#9f9,stroke:#333
    style C fill:#9f9,stroke:#333
    style B fill:#f99,stroke:#333
    style D fill:#f99,stroke:#333
    style E fill:#ff9,stroke:#333
```

**Key Directories**:
- `/usr/etc/` — Vendor defaults (immutable, from image)
- `/etc/` — Local overrides (mutable, persists across updates)
- `/usr/lib/systemd/system/` — Vendor units (immutable)
- `/etc/systemd/system/` — Local units (mutable)

Sources: [roles/osbuild/README.md#L80-L95](roles/osbuild/README.md#L80-L95)

---

## Layer Interaction and Data Flow

### Build-Time Data Flow
```mermaid
flowchart TD
    %% Build-Time Data Flow
    A[Component Files\nfiles/<distro>/<major>/<arch>/components/] -->|Loaded By| B[components.yml]
    B -->|Merges Into| C[_osbuild_bp_packages\n_osbuild_bp_services\n_osbuild_bp_kernel_args]
    C -->|Renders| D[blueprint-components.toml.j2]
    D -->|Generates| E[Blueprint TOML]
    E -->|Input To| F[image-builder CLI]
    F -->|Produces| G[ISO or qcow2 Image]
    
    H[bootc Containerfile] -->|Multi-Stage Build| I[Ansible Runs at Build Time]
    I -->|Compiles To| J[/usr/etc in Image]
    J -->|Combined With| G
    
    style A fill:#9f9,stroke:#333
    style B fill:#bbf,stroke:#333
    style C fill:#bbf,stroke:#333
    style D fill:#bbf,stroke:#333
    style E fill:#9f9,stroke:#333
    style F fill:#f99,stroke:#333
    style G fill:#9f9,stroke:#333
    style H fill:#9f9,stroke:#333
    style I fill:#bbf,stroke:#333
    style J fill:#bbf,stroke:#333
```

Sources: [roles/osbuild/tasks/components.yml#L1-L50](roles/osbuild/tasks/components.yml#L1-L50), [roles/osbuild/tasks/blueprint.yml#L1-L50](roles/osbuild/tasks/blueprint.yml#L1-L50)

### Runtime Data Flow
```mermaid
flowchart TD
    %% Runtime Data Flow
    A[bootc switch\nAtomic Update] -->|Deploys| B[New Image\nWith /usr/etc]
    B -->|Merges With| C[/etc Overrides\nFrom Previous Boot]
    C -->|Produces| D[Runtime Configuration]
    D -->|Used By| E[System Services]
    D -->|Used By| F[User Sessions]
    
    G[User Login] -->|Triggers| H[Firstboot Scripts]
    H -->|Stage 1| I[System Convergence\nansible-pull]
    I -->|Writes| J[Machine Marker]
    H -->|Stage 2| K[yadm Bootstrap]
    K -->|Writes| L[User Marker]
    
    style A fill:#9f9,stroke:#333
    style B fill:#9f9,stroke:#333
    style C fill:#f99,stroke:#333
    style D fill:#ff9,stroke:#333
    style G fill:#f99,stroke:#333
    style H fill:#bbf,stroke:#333
    style I fill:#bbf,stroke:#333
    style K fill:#bbf,stroke:#333
```

Sources: [roles/osbuild/files/firstboot/syncopated-firstboot#L1-L80](roles/osbuild/files/firstboot/syncopated-firstboot#L1-L80)

---

## Build Modes Comparison

The three-layer architecture manifests differently across build modes:

| Aspect | Traditional ISO Build | Bootc Container Build |
|--------|----------------------|-----------------------|
| **Base Image** | Distribution ISO + packages | `quay.io/fedora/fedora-bootc:43` |
| **Host Layer** | Kickstart `%post` scripts | Ansible in Containerfile |
| **User Layer** | `/etc` modifications | `/etc` overrides + firstboot |
| **Update Mechanism** | DNF package updates | `bootc switch` (atomic) |
| **Configuration Compilation** | Post-install (kickstart) | Build-time (Ansible inversion) |
| **Immutability** | Partial (packages immutable, config mutable) | Full (image immutable, `/etc` mutable) |
| **Firstboot** | Kickstart + firstboot scripts | Firstboot scripts only |
| **Use Case** | Bare-metal installation | Immutable infrastructure, GitOps |

Sources: [playbooks/osbuild.yml#L1-L30](playbooks/osbuild.yml#L1-L30), [roles/osbuild/tasks/select_build_mode.yml#L1-L35](roles/osbuild/tasks/select_build_mode.yml#L1-L35)

### Traditional ISO Build Flow
1. **Blueprint Composition**: Components + frame → TOML blueprint
2. **Kickstart Generation**: `syncopated.ks.j2` template renders installer configuration
3. **Image Build**: `image-builder` compiles ISO with kickstart
4. **Firstboot**: Post-install scripts configure system

### Bootc Container Build Flow
1. **Containerfile Generation**: Multi-stage Dockerfile with Ansible
2. **Build-Time Ansible**: Compiles `/usr/etc` configurations
3. **Image Build**: `podman build` creates OCI image
4. **Disk Image**: Optional `image-builder` step creates bootable disk
5. **Firstboot**: Runtime convergence via firstboot scripts

---
## Architectural Benefits

### Deterministic Builds
- **Component-based composition** ensures reproducible package sets
- **Blueprint validation** against JSON schema prevents invalid configurations
- **Immutable layers** eliminate configuration drift between builds

Sources: [schema/intent.schema.json](schema/intent.schema.json), [roles/osbuild/tasks/intent.yml](roles/osbuild/tasks/intent.yml)

### Atomic Updates
- **bootc mode**: `bootc switch` deploys new images atomically
- **Rollback capability**: Previous images remain available for fallback
- **No partial updates**: Entire configuration set changes as a unit

### Separation of Concerns
| Layer | Responsibility | Mutability | Update Cadence |
|-------|---------------|------------|----------------|
| Base Image | OS core, kernel, essential packages | Immutable | Vendor (months) |
| Host Layer | System configuration, services, defaults | Immutable | Build (as needed) |
| User Layer | User preferences, local overrides | Mutable | Runtime (continuous) |

### Security Hardening
- **OpenSCAP integration**: Compliance profiles compiled into image
- **Repository validation**: GPG keys verified at build time
- **Minimal attack surface**: Only necessary packages included via components

Sources: [roles/osbuild/files/fedora/44/x86_64/components/openscap-cis-l2-workstation.yml](roles/osbuild/files/fedora/44/x86_64/components/openscap-cis-l2-workstation.yml), [roles/osbuild/tasks/hardening.yml](roles/osbuild/tasks/hardening.yml)

---
## Implementation Details

### Component File Structure
Each component file (`files/<distro>/<major>/<arch>/components/<name>.yml`) contains:

```yaml
# Example: base.yml
label: "Base system: kernel, networking, CLI tools, ansible runtime"
repo_urls:
  - "https://mirror.cs.princeton.edu/pub/mirrors/fedora/linux/updates/44/Everything/x86_64/"
  - "http://download1.rpmfusion.org/free/fedora/releases/44/Everything/x86_64/os/"
services:
  - "sshd"
  - "NetworkManager"
  - "firewalld"
  - "chronyd"
kernel_args: []
packages:
  - "@headless-management"
  - "@system-tools"
  - "NetworkManager"
  - "ansible-collection-ansible-posix"
  - "chrony"
```

Sources: [roles/osbuild/files/fedora/44/x86_64/components/base.yml#L1-L97](roles/osbuild/files/fedora/44/x86_64/components/base.yml#L1-L97)

### Frame Files
Frame files (`files/<distro>/<major>/<arch>/frames/<name>.toml`) contain static, non-composable settings:

```toml
# Example: workstation.toml
[customizations.timezone]
timezone = "America/New_York"
ntpservers = ["2.fedora.pool.ntp.org"]

[customizations.locale]
languages = ["en_US.UTF-8"]
keyboard = "us"

[customizations.firewall]
ports = ["24800:tcp"]
```

Sources: [roles/osbuild/files/fedora/44/x86_64/frames/workstation.toml#L1-L50](roles/osbuild/files/fedora/44/x86_64/frames/workstation.toml#L1-L50)

### Build Mode Resolution
The system resolves build modes through explicit logic:

```yaml
# From tasks/select_build_mode.yml
osbuild_resolved_build_mode: >-
  {{
    (osbuild_build_bootc | bool)
    | ternary('bootc_image',
      (osbuild_only_generate | bool)
      | ternary('generate_only', 'traditional_iso')
    )
  }}
```

Sources: [roles/osbuild/tasks/select_build_mode.yml#L1-L35](roles/osbuild/tasks/select_build_mode.yml#L1-L35)

---
## Next Steps

For deeper understanding of related concepts:

- **Blueprint Composition**: Learn how components are merged into blueprints in [Component-Based Blueprint Composition](9-component-based-blueprint-composition)
- **Bootc Specifics**: Explore the container-based build process in [Bootc Container Image Builds](13-bootc-container-image-builds)
- **Ansible Inversion**: Understand the build-time Ansible pattern in [Ansible Role Inversion Pattern for Bootc](14-ansible-role-inversion-pattern-for-bootc)
- **Firstboot Details**: See the two-stage convergence implementation in [Firstboot Splash and Ansible-Pull Integration](17-firstboot-splash-and-ansible-pull-integration)
- **Validation**: Learn about schema validation in [Intent Schema and Validation Rules](8-intent-schema-and-validation-rules)