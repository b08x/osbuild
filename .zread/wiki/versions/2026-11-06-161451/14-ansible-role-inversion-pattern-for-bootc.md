This page documents the **Ansible Role Inversion Pattern** as implemented in the `osbuild` role for **bootc container image builds**. It describes how Ansible is used at **build-time** to compile immutable configurations into the container image, rather than modifying runtime state post-deployment. This pattern enables atomic upgrades, declarative infrastructure, and zero-drift deployments.

---

## **Conceptual Overview**

### **Traditional vs. Inverted Ansible Patterns**
The **Ansible Role Inversion Pattern** flips the traditional Ansible workflow:

| **Aspect**               | **Traditional Ansible**                          | **Inverted Ansible (bootc)**                     |
|--------------------------|------------------------------------------------|-----------------------------------------------|
| **Execution Time**       | Post-deployment (runtime)                      | Build-time (image construction)               |
| **Target Path**          | `/etc` (mutable runtime state)                | `/usr/etc` (immutable vendor defaults)        |
| **State Management**     | Imperative (apply changes)                     | Declarative (image IS the desired state)      |
| **Upgrade Mechanism**    | Manual or orchestrated runs                   | Atomic via `bootc switch`                      |
| **Drift Handling**       | Requires periodic reconciliation               | Impossible (image is immutable)               |
| **Testing**              | Runtime validation                             | CI validation before image build               |

**Key Insight**: In the inverted pattern, **the image itself is the desired state**. All configurations are baked into the image, and runtime modifications are either impossible (immutable `/usr`) or explicitly overridden via `/etc`.

Sources: [roles/osbuild/files/bootc/build.yml#L6-L14](roles/osbuild/files/bootc/build.yml#L6-L14)

---

## **Architectural Diagram**

The following Mermaid diagram illustrates the **multi-stage build process** and the **Ansible Role Inversion Pattern** in the bootc workflow:

```mermaid
flowchart TD
    %% Multi-Stage Container Build
    A[Containerfile.bootc.j2] -->|Stage 1: Build Context| B[scratch AS ctx]
    A -->|Stage 2: Ansible Builder| C[bootc Base Image]
    C -->|Install ansible-core| D[Ansible Playbook Execution]
    D -->|Compile Configs to /usr/etc| E[Build-Time Ansible]
    A -->|Stage 3: Runtime Image| F[Final bootc Image]
    E -->|COPY --from=ansible-builder| F
    F -->|Immutable Configs| G[/usr/etc]
    F -->|Vendor Systemd Units| H[/usr/lib/systemd/system]

    %% Runtime Override Path
    G -->|Merged at Runtime| I[/etc]
    I -->|Takes Precedence| G

    %% Key Components
    D -->|Uses| J[build.yml]
    D -->|Templates| K[systemd/, usr/etc/]
    J -->|Defines| L[NVIDIA CDI, Hostname, Kernel Cmdline]
```

**Explanation**:
1. **Stage 1 (`ctx`)**: Copies build scripts and Ansible playbooks into a scratch container.
2. **Stage 2 (`ansible-builder`)**: Installs `ansible-core` and runs the **build-time playbook** (`build.yml`) to compile configurations into `/usr/etc` and `/usr/lib/systemd`.
3. **Stage 3 (Runtime Image)**: Copies the compiled configurations from the `ansible-builder` stage into the final image.
4. **Runtime**: Systemd merges `/usr/etc` (vendor defaults) with `/etc` (runtime overrides), with `/etc` taking precedence.

Sources:
- [roles/osbuild/templates/Containerfile.bootc.j2#L10-L45](roles/osbuild/templates/Containerfile.bootc.j2#L10-L45)
- [roles/osbuild/files/bootc/build.yml#L29-L74](roles/osbuild/files/bootc/build.yml#L29-L74)

---

## **Implementation Details**

### **1. Containerfile Structure**
The `Containerfile.bootc.j2` template implements a **multi-stage build** to separate build-time dependencies (Ansible) from the runtime image:

- **Stage 1 (`ctx`)**: Contains build scripts (`build.sh`) and Ansible playbooks (`build.yml`).
- **Stage 2 (`ansible-builder`)**: Installs `ansible-core` and executes the build-time playbook to compile configurations into `/usr/etc` and `/usr/lib/systemd`.
- **Stage 3 (Runtime)**: Copies the compiled configurations from Stage 2 and adds the final runtime dependencies.

**Key Directives**:
```dockerfile
COPY --from=ansible-builder /usr/etc /usr/etc
COPY --from=ansible-builder /usr/lib/systemd /usr/lib/systemd
```
These commands embed the **build-time compiled configurations** into the final image.

Sources: [roles/osbuild/templates/Containerfile.bootc.j2#L43-L45](roles/osbuild/templates/Containerfile.bootc.j2#L43-L45)

---

### **2. Build-Time Ansible Playbook (`build.yml`)**
The **inverted playbook** (`files/bootc/build.yml`) runs **inside the container during build** and performs the following:

#### **Systemd Vendor Units**
- Creates directories for vendor systemd units (`/usr/lib/systemd/system`, `/usr/lib/systemd/user`).
- Templates **NVIDIA CDI service** into `/usr/lib/systemd/system/nvidia-cdi-refresh.service` if the `nvidia` component is selected.

```yaml
- name: Template NVIDIA CDI systemd service
  ansible.builtin.template:
    src: systemd/nvidia-cdi-refresh.service.j2
    dest: /usr/lib/systemd/system/nvidia-cdi-refresh.service
    mode: "0644"
  when: "'nvidia' in osbuild_blueprint_components"
```

Sources: [roles/osbuild/files/bootc/build.yml#L39-L45](roles/osbuild/files/bootc/build.yml#L39-L45)

#### **Immutable Vendor Defaults (`/usr/etc`)**
- Creates `/usr/etc` and subdirectories (`/usr/etc/kernel`, `/usr/etc/kernel/cmdline.d`).
- Templates **hostname**, **os-release**, and **fstab** into `/usr/etc`.
- Templates **kernel command-line snippets** into `/usr/etc/kernel/cmdline.d/`.

**Example**:
```yaml
- name: Template hostname to /usr/etc
  ansible.builtin.template:
    src: usr/etc/hostname.j2
    dest: /usr/etc/hostname
    mode: "0644"
  when: osbuild_blueprint_name is defined
```

**Runtime Behavior**:
- At boot, systemd merges `/usr/etc` (vendor defaults) with `/etc` (runtime overrides).
- Files in `/etc` **take precedence**, allowing runtime customization without modifying the image.

Sources: [roles/osbuild/files/bootc/build.yml#L54-L97](roles/osbuild/files/bootc/build.yml#L54-L97)

#### **NVIDIA-Specific Configurations**
- Adds **kernel parameters** for NVIDIA (`rd.driver.blacklist=nouveau`, `nvidia-drm.modeset=1`) to `/usr/etc/kernel/cmdline.d/10-nvidia.conf`.
- Enables the **NVIDIA CDI service** in the Containerfile.

Sources:
- [roles/osbuild/files/bootc/build.yml#L115-L122](roles/osbuild/files/bootc/build.yml#L115-L122)
- [roles/osbuild/templates/Containerfile.bootc.j2#L94](roles/osbuild/templates/Containerfile.bootc.j2#L94)

---

### **3. Build Script (`build.sh.j2`)**
The `build.sh` script is executed **during container build** (Stage 3) and performs the following:

1. **Repository Bootstrap**:
   - Installs third-party repositories (e.g., RPMFusion, NVIDIA, COPR) before package installation.
   - Example:
     ```bash
     dnf5 install -y --nodocs rpmfusion-free-release rpmfusion-nonfree-release
     ```

2. **Package Installation**:
   - Installs packages from **selected components** (`osbuild_blueprint_components`).
   - Example:
     ```bash
     dnf5 install -y --nodocs {{ comp.packages | join(' ') }}
     ```

3. **Flatpak Installation**:
   - Installs system Flatpaks (e.g., from Flathub) if defined in components.

4. **User Configuration**:
   - Creates the default user (`osbuild_user_name`) with groups, SSH keys, and sudoers.
   - Example:
     ```bash
     useradd -m -s /bin/bash -c "{{ osbuild_user_description }}" "{{ osbuild_user_name }}"
     ```

5. **Service Management**:
   - Enables services defined in components (e.g., `podman.socket`, `nvidia-cdi-refresh`).
   - Example:
     ```bash
     systemctl enable {{ service }}
     ```

6. **Graphical Target**:
   - Sets `graphical.target` as the default if a display manager (GDM, LightDM, SDDM) is detected.

Sources: [roles/osbuild/templates/build.sh.j2](roles/osbuild/templates/build.sh.j2)

---

### **4. Component-Driven Configuration**
The **Ansible Role Inversion Pattern** is **component-aware**. Each component (e.g., `nvidia`, `base`, `cosmic-desktop`) defines:
- **Packages** to install.
- **Services** to enable.
- **Kernel arguments** to apply.
- **Repositories** to add.
- **Bootc-specific configurations** (e.g., `bootc_repos`, `copr_repos`, `flatpaks`).

**Example: NVIDIA Component (`nvidia.yml`)**:
```yaml
label: "NVIDIA proprietary driver, CUDA toolkit and container toolkit (negativo17)"
repo_urls:
  - "https://negativo17.org/repos/nvidia/fedora-44/x86_64/"
  - "https://nvidia.github.io/libnvidia-container/stable/rpm/x86_64"
services:
  - "nvidia-cdi-refresh"
kernel_args:
  - "rd.driver.blacklist=nouveau"
  - "nvidia-drm.modeset=1"
bootc_repos:
  - |
    cat > /etc/yum.repos.d/fedora-nvidia.repo << 'REPOEOF'
    [fedora-nvidia]
    name=negativo17 - Nvidia
    baseurl=https://negativo17.org/repos/nvidia/fedora-44/x86_64/
    enabled=1
    gpgcheck=1
    gpgkey=https://negativo17.org/repos/RPM-GPG-KEY-slaanesh
    REPOEOF
```

**How It Works**:
1. The `components.yml` task loads all selected components and merges their configurations.
2. The `build.sh.j2` script uses these merged configurations to:
   - Add repositories (`bootc_repos`).
   - Install packages (`packages`).
   - Enable services (`services`).
   - Apply kernel arguments (`kernel_args`).

Sources:
- [roles/osbuild/files/fedora/44/x86_64/components/nvidia.yml](roles/osbuild/files/fedora/44/x86_64/components/nvidia.yml)
- [roles/osbuild/tasks/components.yml](roles/osbuild/tasks/components.yml)

---

## **Build Mode Selection**
The `osbuild` role supports **three build modes**, with the **Ansible Role Inversion Pattern** applying exclusively to the `bootc_image` mode:

| **Mode**               | **Description**                                                                 | **Ansible Role Inversion** |
|------------------------|-------------------------------------------------------------------------------|-----------------------------|
| `bootc_image`          | Builds a **bootc container image** with immutable configurations.           | ✅ Yes                      |
| `generate_only`        | Generates a **blueprint and build script** (no actual build).                 | ❌ No                       |
| `traditional_iso`      | Builds a **traditional ISO** using `image-builder`.                          | ❌ No                       |

**Mode Selection Logic**:
```yaml
osbuild_resolved_build_mode: >-
  {{
    (osbuild_build_bootc | bool)
    | ternary('bootc_image',
      (osbuild_only_generate | bool)
      | ternary('generate_only', 'traditional_iso')
    )
  }}
```

Sources:
- [roles/osbuild/tasks/select_build_mode.yml#L15-L24](roles/osbuild/tasks/select_build_mode.yml#L15-L24)
- [roles/osbuild/tasks/main.yml#L139-L149](roles/osbuild/tasks/main.yml#L139-L149)

---

## **Bootc-Specific Workflow**
The `bootc.yml` task file orchestrates the **bootc build process**:

1. **Install Prerequisites**:
   - Installs `podman`, `buildah`, `skopeo`, and `jq` on the build host.

2. **Create Workspace**:
   - Sets up a workspace directory (`osbuild_bootc_workspace`) for build artifacts.

3. **Template Containerfile**:
   - Renders `Containerfile.bootc.j2` into the workspace.

4. **Template Build Scripts**:
   - Renders `build.sh.j2` and copies the **build-time Ansible playbook** (`files/bootc/build.yml`).

5. **Template Disk Configurations**:
   - Renders `disk.toml.j2` and `iso.toml.j2` for `image-builder`.

6. **Build Container Image**:
   - Uses `podman_image` to build the container image from the workspace.
   - Example:
     ```yaml
     containers.podman.podman_image:
       name: "{{ osbuild_bootc_image_name }}"
       tag: "{{ osbuild_bootc_image_tag }}"
       path: "{{ osbuild_bootc_workspace }}"
       build:
         format: oci
         extra_args: "--pull=newer --network=host"
     ```

7. **Build Disk Image (Optional)**:
   - Uses `image-builder` to create a **bootable disk image** (ISO, QCOW2, etc.) from the container image.
   - Example:
     ```yaml
     image-builder build {{ osbuild_bootc_image_type }}
       --bootc-ref {{ osbuild_bootc_image_name }}:{{ osbuild_bootc_image_tag }}
       --output-dir {{ osbuild_bootc_output_dir }}
     ```

8. **Verify Image**:
   - Runs the container to verify installed packages (`podman run --rm <image> rpm -qa`).

Sources: [roles/osbuild/tasks/bootc.yml](roles/osbuild/tasks/bootc.yml)

---

## **Runtime Behavior**
### **Immutable Infrastructure**
- **`/usr/etc`**: Contains **vendor defaults** compiled at build-time. These are **immutable** and part of the image.
- **`/etc`**: Runtime overrides. Files here **take precedence** over `/usr/etc`.
- **`/usr/lib/systemd/system`**: Vendor systemd units (e.g., `nvidia-cdi-refresh.service`). These are **immutable** and enabled at build-time.

### **Atomic Upgrades**
- Use `bootc switch` to upgrade to a new image:
  ```bash
  sudo bootc switch {{ osbuild_bootc_image_name }}:{{ osbuild_bootc_image_tag }}
  ```
- The new image includes **all configurations** (no drift).

### **Runtime Customization**
- To override a vendor default, place a file in `/etc`. For example:
  - To override `/usr/etc/hostname`, create `/etc/hostname`.
  - To override a systemd unit, place a file in `/etc/systemd/system/`.

Sources: [roles/osbuild/files/bootc/build.yml#L47-L53](roles/osbuild/files/bootc/build.yml#L47-L53)

---

## **Pros and Cons Analysis**

| **Aspect**               | **Pros**                                                                 | **Cons**                                                                 |
|--------------------------|--------------------------------------------------------------------------|--------------------------------------------------------------------------|
| **Immutability**         | Zero drift; configurations are part of the image.                     | Runtime customization requires `/etc` overrides.                        |
| **Atomic Upgrades**      | `bootc switch` upgrades the entire system (OS + configs) atomically.   | Rollbacks require switching to a previous image.                       |
| **Declarative**          | The image **is** the desired state.                                      | Debugging requires rebuilding the image.                                |
| **Testability**          | Configurations can be validated in CI before building.                  | Testing requires a container runtime (Podman/Docker).                   |
| **Performance**          | No runtime Ansible execution; faster deployments.                       | Build-time Ansible adds complexity to the image build process.         |
| **Flexibility**          | Runtime overrides via `/etc` are still possible.                       | Overrides are not part of the image; may lead to drift if not managed.  |

Sources: [roles/osbuild/files/bootc/build.yml#L10-L14](roles/osbuild/files/bootc/build.yml#L10-L14)

---

## **Comparison with Traditional ISO Builds**

| **Feature**                     | **Bootc (Inverted Ansible)**                          | **Traditional ISO**                                      |
|---------------------------------|------------------------------------------------------|----------------------------------------------------------|
| **Configuration Time**          | Build-time (immutable)                                | Runtime (mutable)                                        |
| **Upgrade Mechanism**           | `bootc switch` (atomic)                               | Reinstall or manual updates                              |
| **Configuration Drift**         | Impossible (image is immutable)                       | Possible (runtime modifications)                         |
| **Ansible Execution**           | Inside container during build                         | On live system post-deployment                           |
| **Target Path**                 | `/usr/etc`, `/usr/lib/systemd/system`                | `/etc`, `/usr/lib/systemd/system`                       |
| **Use Case**                    | Cloud, containers, edge devices                       | Bare-metal, VMs, traditional deployments                 |
| **Build Tool**                  | `podman`, `image-builder` (for disk images)           | `image-builder`, `osbuild`                               |

Sources:
- [roles/osbuild/tasks/bootc.yml](roles/osbuild/tasks/bootc.yml)
- [roles/osbuild/tasks/build.yml](roles/osbuild/tasks/build.yml)

---

## **Getting Started with Bootc Builds**

### **Prerequisites**
1. **Build Host**: Fedora, AlmaLinux, or Rocky Linux.
2. **Tools**: `podman`, `buildah`, `skopeo`, `jq`, `ansible-core`.
3. **Bootc Base Image**: e.g., `quay.io/fedora/fedora-bootc:43`.

### **Example Playbook**
```yaml
- name: Build a bootc container image
  hosts: builder
  become: true
  vars:
    osbuild_build_bootc: true
    osbuild_blueprint_name: "my-workstation"
    osbuild_blueprint_components:
      - base
      - gnome-desktop
      - nvidia
    osbuild_bootc_base_image: "quay.io/fedora/fedora-bootc:44"
    osbuild_bootc_image_name: "quay.io/myorg/workstation"
    osbuild_bootc_image_tag: "latest"
  roles:
    - role: osbuild
```

### **Build and Deploy**
1. **Build the Image**:
   ```bash
   ansible-playbook playbooks/osbuild.yml -e osbuild_build_bootc=true
   ```
2. **Switch to the Image** (on a bootc system):
   ```bash
   sudo bootc switch quay.io/myorg/workstation:latest
   ```
3. **Reboot**:
   ```bash
   sudo systemctl reboot
   ```

Sources:
- [playbooks/osbuild.yml](playbooks/osbuild.yml)
- [roles/osbuild/tasks/bootc.yml#L122-L134](roles/osbuild/tasks/bootc.yml#L122-L134)

---
## **Next Steps**
- To understand the **component-based composition** of blueprints, see [Component-Based Blueprint Composition](9-component-based-blueprint-composition).
- To explore **traditional ISO builds**, see [Traditional ISO Builds](12-traditional-iso-builds).
- To learn about **disk layout and volume sizing**, see [Disk Layout and Volume Sizing Logic](11-disk-layout-and-volume-sizing-logic).