This documentation covers the **bootc container image build** system, which enables atomic, immutable OS updates via container-based images. The system implements the **Ansible Role Inversion Pattern**, where Ansible runs at build-time to compile configurations into the image rather than post-deployment. This approach ensures declarative, testable, and drift-free infrastructure.

---

## Architecture Overview

The bootc build system operates on a **multi-stage container build** architecture with a fundamental inversion of traditional Ansible patterns:

```mermaid
graph TD
    A[Build Host] -->|1. Prepare| B[bootc Workspace]
    B -->|2. Template| C[Containerfile]
    B -->|3. Template| D[build.sh]
    B -->|4. Copy| E[Ansible Playbook]
    B -->|5. Copy| F[Templates]
    C -->|6. Build| G[Podman Build]
    G -->|7. Output| H[OCI Container Image]
    H -->|8. Optional| I[bootc-image-builder]
    I -->|9. Output| J[Bootable Disk Image]

    style A fill:#f9f,stroke:#333
    style H fill:#bbf,stroke:#333
    style J fill:#bbf,stroke:#333
```

**Key Architectural Principles:**
- **Build-time Compilation**: Ansible executes INSIDE the Containerfile during image build, not post-deployment
- **Immutable Vendor Defaults**: Configurations target `/usr/etc` (vendor layer) instead of `/etc` (local overrides)
- **Atomic Updates**: Configuration changes require rebuilding the image (`bootc switch`)
- **Separation of Concerns**: Build-time defaults vs runtime overrides

**Directory Structure:**
| Path | Purpose | Mutability |
|------|---------|------------|
| `/usr/etc/` | Vendor defaults (immutable, part of image) | Immutable |
| `/usr/lib/systemd/system/` | Vendor systemd units | Immutable |
| `/usr/etc/kernel/cmdline.d/` | Kernel parameter snippets | Immutable |
| `/etc/` | Local runtime overrides | Mutable |

Sources: [roles/osbuild/README.md](roles/osbuild/README.md#L80-L120), [roles/osbuild/templates/Containerfile.bootc.j2](roles/osbuild/templates/Containerfile.bootc.j2#L1-L30)

---

## Build Modes Comparison

The osbuild role supports two distinct build modes. The bootc mode is designed for immutable infrastructure patterns:

| Aspect | Traditional ISO | Bootc Container |
|--------|----------------|-----------------|
| **Output** | ISO/qcow2/ami | OCI container + bootable disk |
| **Updates** | DNF package updates | Atomic container updates (`bootc switch`) |
| **Configuration** | `/etc` (mutable) | `/usr/etc` (vendor) + `/etc` (overrides) |
| **Ansible Execution** | Post-deployment | Build-time (inverted pattern) |
| **Use Case** | Bare-metal installation | Immutable infrastructure, GitOps |
| **Build Tool** | `image-builder` | `podman build` + `bootc-image-builder` |
| **Runtime Merge** | N/A | `/usr/etc` + `/etc` (systemd merge) |

**When to use bootc:**
- Atomic, image-based OS updates are required
- GitOps workflows are implemented
- Guaranteed configuration consistency is critical
- Testing exact runtime state in CI is needed

**When to use traditional:**
- Bootable ISO for bare-metal installation is needed
- Traditional package-based updates are preferred
- Maximum runtime flexibility is required

Sources: [roles/osbuild/README.md](roles/osbuild/README.md#L120-L145), [roles/osbuild/tasks/select_build_mode.yml](roles/osbuild/tasks/select_build_mode.yml#L1-L35)

---

## Build Process Flow

The bootc build process follows a **multi-stage workflow** with clear separation of concerns:

```mermaid
flowchart TD
    A[Start bootc Build] --> B[Install Prerequisites]
    B --> C[Create Workspace]
    C --> D[Template Containerfile]
    D --> E[Template build.sh]
    E --> F[Copy Ansible Playbook]
    F --> G[Copy Templates]
    G --> H[Template Disk Config]
    H --> I[Build Container Image]
    I --> J[Verify Container]
    J --> K{Build Disk Image?}
    K -->|Yes| L[Build Disk Image]
    K -->|No| M[Complete]
    L --> M

    style A fill:#0a0,stroke:#333
    style I fill:#08f,stroke:#333
    style L fill:#08f,stroke:#333
    style M fill:#0a0,stroke:#333
```

**Stage Details:**

1. **Infrastructure Setup** (`tasks/bootc.yml`):
   - Installs prerequisites: `podman`, `buildah`, `skopeo`, `jq`
   - Creates workspace directory (`osbuild_bootc_workspace`)
   - Creates `build_files` subdirectory

2. **Template Generation**:
   - **Containerfile**: Multi-stage Dockerfile with Ansible build environment
   - **build.sh**: Custom build script for additional customizations
   - **build.yml**: Build-time Ansible playbook for configuration compilation
   - **Disk Config**: `disk.toml` and `iso.toml` for bootable disk images

3. **Container Build** (`containers.podman.podman_image`):
   - Builds OCI container image with `--pull=newer --network=host`
   - Uses multi-stage build to separate build tools from runtime image

4. **Verification**:
   - Lists RPM packages in built container
   - Displays build summary with image name and tag

5. **Optional Disk Image** (`when: osbuild_bootc_build_disk_image`):
   - Uses `image-builder` to create bootable disk image
   - Supports ISO, qcow2, and raw formats
   - Configures root filesystem type (btrfs, ext4, xfs)

Sources: [roles/osbuild/tasks/bootc.yml](roles/osbuild/tasks/bootc.yml#L1-L134), [roles/osbuild/templates/Containerfile.bootc.j2](roles/osbuild/templates/Containerfile.bootc.j2#L1-L122)

---

## Containerfile Architecture

The bootc Containerfile implements a **three-stage build process**:

```mermaid
graph LR
    A[Stage 1: Build Context] --> B[Stage 2: Ansible Builder]
    B --> C[Stage 3: Runtime Image]
    
    subgraph Stage 1
    A1[COPY build_files /]
    end
    
    subgraph Stage 2
    B1[FROM base image]
    B2[Install ansible-core]
    B3[COPY Ansible playbook]
    B4[COPY templates]
    B5[RUN ansible-playbook]
    end
    
    subgraph Stage 3
    C1[FROM base image]
    C2[COPY --from=ansible-builder /usr/etc /usr/etc]
    C3[COPY --from=ansible-builder /usr/lib/systemd /usr/lib/systemd]
    C4[COPY bootc config]
    C5[LABEL metadata]
    C6[RUN build.sh]
    end
```

**Stage Breakdown:**

| Stage | Purpose | Base Image | Key Operations |
|-------|---------|------------|----------------|
| **ctx** | Build context | `scratch` | Copy build files |
| **ansible-builder** | Build-time configuration | `osbuild_bootc_base_image` | Install ansible-core, run playbook |
| **Runtime** | Final image | `osbuild_bootc_base_image` | Copy compiled configs, run build.sh |

**Key Features:**
- **Immutable Configurations**: Ansible compiles configs into `/usr/etc` at build time
- **Multi-stage Efficiency**: Build tools (ansible-core) are not included in final image
- **Cache Optimization**: Uses `--mount=type=cache` for faster rebuilds
- **Security**: Makes `/opt` immutable to prevent package installation issues

Sources: [roles/osbuild/templates/Containerfile.bootc.j2](roles/osbuild/templates/Containerfile.bootc.j2#L1-L122)

---

## Ansible Role Inversion Pattern

The **Ansible Role Inversion Pattern** is the core innovation of the bootc build system:

```mermaid
graph TD
    subgraph Traditional Pattern
    A1[Deploy Image] --> B1[Run Ansible]
    B1 --> C1[Modify /etc]
    C1 --> D1[Mutable State]
    end

    subgraph Inverted Pattern
    A2[Build Container] --> B2[Run Ansible]
    B2 --> C2[Compile /usr/etc]
    C2 --> D2[Immutable Image]
    D2 --> E2[Runtime Merge]
    E2 --> F2[/usr/etc + /etc]
    end

    style A1 fill:#f96,stroke:#333
    style D1 fill:#f96,stroke:#333
    style A2 fill:#6f9,stroke:#333
    style D2 fill:#6f9,stroke:#333
    style F2 fill:#6f9,stroke:#333
```

**Pattern Comparison:**

| Aspect | Traditional | Inverted (bootc) |
|--------|-------------|------------------|
| **Ansible Execution** | Post-deployment | Build-time |
| **Target Directory** | `/etc` | `/usr/etc` |
| **State** | Mutable | Immutable |
| **Updates** | Incremental | Atomic |
| **Drift** | Possible | Impossible |
| **Testing** | Runtime | Build-time |

**Build-time Playbook** (`files/bootc/build.yml`):
- Runs INSIDE the Containerfile during build
- Targets `/usr/lib/systemd/system` for vendor units
- Targets `/usr/etc` for vendor configurations
- Creates kernel command line snippets in `/usr/etc/kernel/cmdline.d/`
- Supports NVIDIA CDI setup for GPU containers

**Runtime Behavior:**
- Systemd merges `/usr/etc` (vendor) with `/etc` (local) at runtime
- Local overrides in `/etc` take precedence
- `bootc switch` atomically updates both vendor and runtime configurations

Sources: [roles/osbuild/files/bootc/build.yml](roles/osbuild/files/bootc/build.yml#L1-L137), [roles/osbuild/README.md](roles/osbuild/README.md#L80-L120)

---

## Configuration Variables

The bootc build system is controlled by a comprehensive set of variables:

### Core bootc Variables

| Variable | Default | Description |
|----------|---------|-------------|
| `osbuild_build_bootc` | `false` | Enable bootc container image build mode |
| `osbuild_bootc_image_name` | `quay.io/syncopated/{blueprint}` | Container image name |
| `osbuild_bootc_image_tag` | `latest` | Container image tag |
| `osbuild_bootc_base_image` | `quay.io/fedora/fedora-bootc:43` | Base image for bootc builds |
| `osbuild_bootc_workspace` | `/tmp/bootc-workspace` | Build workspace directory |
| `osbuild_bootc_build_disk_image` | `false` | Build bootable disk image from container |
| `osbuild_bootc_image_type` | `qcow2` | Disk image type (qcow2, iso, raw) |
| `osbuild_bootc_rootfs` | `btrfs` | Root filesystem type (btrfs, ext4, xfs) |
| `osbuild_bootc_output_dir` | `{output_dir}/bootc` | Output directory for disk images |
| `osbuild_bootc_build_timeout` | `7200` | Build timeout in seconds (2 hours) |

### Ansible Inversion Variables

| Variable | Default | Description |
|----------|---------|-------------|
| `osbuild_include_fstab` | `false` | Include fstab in `/usr/etc` |
| `osbuild_kernel_cmdline_snippets` | `[]` | Kernel command line snippets |
| `osbuild_user_name` | `osadmin` | Default user in container |
| `osbuild_user_groups` | `wheel, libvirt` | Default user groups |

Sources: [roles/osbuild/defaults/main.yml](roles/osbuild/defaults/main.yml#L600-L658)

---

## Example Playbooks

The repository includes several bootc container build examples:

### Fedora 44 COSMIC Container
```yaml
# playbooks/osbuild-fedora44-cosmic-container.yml
- name: Prepare Fedora 44 COSMIC minimal core desktop container
  hosts: builder
  vars:
    osbuild_distro: "fedora-44"
    osbuild_image_type: generic-container
    osbuild_blueprint_name: "fedora-44-cosmic-container"
    osbuild_blueprint_components: [base, cosmic-core]
    osbuild_build_bootc: false  # Uses traditional container build
```

### Fedora 44 Sway Container
```yaml
# playbooks/osbuild-fedora44-sway-container.yml
- name: Prepare Fedora 44 Sway minimal desktop container
  hosts: builder
  vars:
    osbuild_distro: "fedora-44"
    osbuild_image_type: generic-container
    osbuild_blueprint_name: "fedora-44-sway-container"
    osbuild_blueprint_components: [base, sway]
    osbuild_build_bootc: false
```

### Rocky Linux CUDA Container
```yaml
# playbooks/osbuild-rocky-cuda-container.yml
- name: Prepare Rocky Linux 10.2 CUDA application container
  hosts: builder
  vars:
    osbuild_distro: "rocky-10.2"
    osbuild_image_type: container
    osbuild_blueprint_name: "rocky-10-2-cuda-container"
    osbuild_blueprint_components: [cuda-container]
    osbuild_build_bootc: false
    osbuild_sources: []  # Empty for cross-distro builds
```

**Note**: These examples use `osbuild_build_bootc: false` and rely on the traditional `image-builder` container type. For true bootc builds, set `osbuild_build_bootc: true`.

Sources: [playbooks/osbuild-fedora44-cosmic-container.yml](playbooks/osbuild-fedora44-cosmic-container.yml#L1-L73), [playbooks/osbuild-fedora44-sway-container.yml](playbooks/osbuild-fedora44-sway-container.yml#L1-L73), [playbooks/osbuild-rocky-cuda-container.yml](playbooks/osbuild-rocky-cuda-container.yml#L1-L97)

---

## Build Execution

### Prerequisites
```bash
# Install required packages on build host
sudo dnf install podman buildah skopeo jq

# Enable Podman socket (if using rootful builds)
sudo systemctl enable --now podman.socket
```

### Running a bootc Build
```bash
# Set bootc mode and run playbook
ansible-playbook playbooks/build.yml \
  -e osbuild_build_bootc=true \
  -e osbuild_blueprint_name=my-bootc-image \
  -e osbuild_blueprint_components=[base,cosmic-core] \
  -e osbuild_bootc_image_name=my-registry/my-image \
  -e osbuild_bootc_image_tag=v1.0.0

# Or use a profile
ansible-playbook playbooks/build.yml -e @profiles/my-bootc-profile.yml
```

### Building Bootable Disk Image
```bash
# Enable disk image build
ansible-playbook playbooks/build.yml \
  -e osbuild_build_bootc=true \
  -e osbuild_bootc_build_disk_image=true \
  -e osbuild_bootc_image_type=iso \
  -e osbuild_bootc_rootfs=ext4
```

### Post-Build Operations
```bash
# List built images
podman images

# Run container
podman run --rm -it localhost/my-bootc-image:latest

# Switch to new image on bootc system
sudo bootc switch my-registry/my-image:v1.0.0

# Verify image
podman run --rm localhost/my-bootc-image:latest rpm -qa
```

Sources: [roles/osbuild/tasks/bootc.yml](roles/osbuild/tasks/bootc.yml#L1-L134)

---
## Advanced Features

### NVIDIA CDI Support

The bootc build system includes **NVIDIA Container Device Interface (CDI)** support for GPU-accelerated containers:

```yaml
# In component file or playbook vars
osbuild_blueprint_components:
  - nvidia
  - cuda-container
```

**CDI Features:**
- Automatic generation of CDI specification files
- NVIDIA kernel driver blacklisting (nouveau)
- Kernel parameter configuration for NVIDIA DRM
- Systemd service for CDI refresh

**Usage:**
```bash
# Run container with GPU access
podman run --rm --device nvidia.com/gpu=all \
  localhost/my-nvidia-image:latest nvidia-smi

# Verify CUDA toolkit
podman run --rm --device nvidia.com/gpu=all \
  localhost/my-cuda-image:latest nvcc --version
```

Sources: [roles/osbuild/templates/Containerfile.bootc.j2](roles/osbuild/templates/Containerfile.bootc.j2#L80-L100), [roles/osbuild/files/bootc/build.yml](roles/osbuild/files/bootc/build.yml#L40-L60)

### Kernel Command Line Customization

Custom kernel parameters can be configured via snippets:

```yaml
osbuild_kernel_cmdline_snippets:
  - name: "quiet"
    cmdline: "quiet splash"
  - name: "nvidia"
    cmdline: "rd.driver.blacklist=nouveau modprobe.blacklist=nouveau nvidia-drm.modeset=1"
```

These are written to `/usr/etc/kernel/cmdline.d/{name}.conf` and merged at boot time.

Sources: [roles/osbuild/files/bootc/build.yml](roles/osbuild/files/bootc/build.yml#L80-L100)

---
## Troubleshooting

### Common Issues

| Issue | Cause | Solution |
|-------|-------|----------|
| **Build fails with missing packages** | Base image lacks required packages | Update `osbuild_bootc_base_image` to include needed packages |
| **Ansible playbook fails in container** | Missing ansible-core | Ensure base image has ansible-core or add to ansible-builder stage |
| **bootc switch fails** | Image not signed | Sign image with `cosign` or disable signature verification |
| **GPU not accessible in container** | Missing CDI configuration | Include `nvidia` component and verify CDI service is enabled |
| **Disk image build timeout** | Insufficient resources | Increase `osbuild_bootc_build_timeout` or allocate more resources |

### Debugging Commands

```bash
# View build logs
journalctl -u podman -f

# Inspect container image
podman inspect localhost/my-image:latest

# Check bootc status
sudo bootc status

# Verify CDI devices
ls /etc/cdi/

# Test kernel parameters
cat /proc/cmdline
```

Sources: [roles/osbuild/tasks/bootc.yml](roles/osbuild/tasks/bootc.yml#L60-L134)

---
## Integration with Other Systems

### Relationship to Traditional Builds

The bootc build system coexists with the traditional ISO build system:

```mermaid
graph TD
    A[osbuild Role] --> B{Build Mode?}
    B -->|bootc=true| C[bootc.yml]
    B -->|bootc=false| D[blueprint.yml + build.yml]
    
    C --> E[Containerfile]
    C --> F[podman build]
    C --> G[OCI Image]
    
    D --> H[Blueprint TOML]
    D --> I[image-builder]
    D --> J[ISO/qcow2]
    
    G -->|Optional| I
```

**Shared Infrastructure:**
- Component file system (same components for both modes)
- Repository configuration
- Package tracking
- Validation framework

### Ansible Role Inversion in Practice

The inversion pattern enables **GitOps workflows**:

```mermaid
flowchart TD
    A[Git Repository] -->|1. Commit| B[CI Pipeline]
    B -->|2. Build| C[bootc Image]
    C -->|3. Push| D[Container Registry]
    D -->|4. Pull| E[Production System]
    E -->|5. Switch| F[New Image]
    F -->|6. Reboot| G[Updated System]

    style A fill:#0a0,stroke:#333
    style G fill:#0a0,stroke:#333
```

**Benefits:**
- **Declarative**: Image definition is version-controlled
- **Testable**: Validate configurations in CI before deployment
- **Atomic**: Updates are all-or-nothing
- **Reproducible**: Same image every time

Sources: [roles/osbuild/README.md](roles/osbuild/README.md#L80-L120)

---
## Next Steps

For deeper understanding of related concepts:

- **Ansible Role Inversion Pattern**: [Ansible Role Inversion Pattern for Bootc](14-ansible-role-inversion-pattern-for-bootc)
- **Component-Based Composition**: [Component-Based Blueprint Composition](9-component-based-blueprint-composition)
- **Traditional Builds**: [Traditional ISO Builds](12-traditional-iso-builds)
- **Progress Monitoring**: [Live Build Progress Viewer (TUI)](15-live-build-progress-viewer-tui)