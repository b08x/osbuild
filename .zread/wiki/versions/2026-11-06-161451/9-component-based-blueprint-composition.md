This page explains how **OSBuild** constructs image blueprints from reusable, modular components. The system replaces monolithic static blueprints with a **composable architecture** where administrators select pre-defined components (e.g., `base`, `desktop`, `nvidia`, `openscap-cis-l2-workstation`) and the role merges them into a single blueprint TOML file. This approach enables **deterministic builds**, **package parity validation**, and **cross-distribution consistency**.

---

## Architecture Overview

The component-based composition system follows a **three-layer hierarchy**:

1. **Components**: Reusable YAML files defining packages, services, repositories, and customizations for specific functionality (e.g., `base.yml`, `nvidia.yml`, `openscap-cis-l2-workstation.yml`).
2. **Frames**: Static TOML files providing non-composable blueprint sections (e.g., firewall rules, timezone, locale).
3. **Intent**: A JSON schema-validated configuration that selects components and sets build parameters.

```mermaid
graph TD
    A[Intent Schema] -->|validates| B[osbuild_blueprint_components]
    B -->|selects| C[Component Files]
    C -->|merged by| D[tasks/components.yml]
    D -->|renders| E[blueprint-components.toml.j2]
    E -->|produces| F[Final Blueprint TOML]
    F -->|consumed by| G[image-builder]
    C -->|includes| H[TOML Fragments]
    C -->|references| I[Repository URLs]
    J[Static Frame] -->|injected into| E
```

**Key Directories**:
- Components: `roles/osbuild/files/<distro>/<major>/<arch>/components/`
- Frames: `roles/osbuild/files/<distro>/<major>/<arch>/frames/`
- Templates: `roles/osbuild/templates/`

Sources: [roles/osbuild/tasks/components.yml](roles/osbuild/tasks/components.yml#L1-L82), [roles/osbuild/templates/blueprint-components.toml.j2](roles/osbuild/templates/blueprint-components.toml.j2#L1-L53), [schema/intent.schema.json](schema/intent.schema.json#L1-L50)

---

## Component File Schema

Each component is a **YAML file** with the following fields. All fields except `label` and `packages` are optional.

| Field | Type | Purpose | Example |
|-------|------|---------|---------|
| `label` | string | Human-readable description | `"Base system: kernel, networking, CLI tools"` |
| `packages` | list | Package names (supports `@comps` groups) | `["kernel", "@headless-management"]` |
| `repo_urls` | list | Extra repository URLs for depsolving | `["https://download.copr.fedorainfracloud.org/..."]` |
| `services` | list | Systemd services to enable | `["sshd", "NetworkManager"]` |
| `kernel_args` | list | Kernel command-line arguments | `["mitigations=off"]` |
| `fragment` | string | TOML fragment file to inject | `"nvidia.toml"` |
| `flatpaks` | list | Flatpak IDs for bootc builds | `["org.gnome.Extensions"]` |
| `bootc_repos` | list | Shell snippets for bootc repositories | `["echo '...' > /etc/yum.repos.d/..."]` |
| `copr_repos` | list | COPR repository names | `["b08x/syncopated"]` |
| `user_groups` | list | Supplementary groups for installer users | `["libvirt", "docker"]` |
| `openscap_unselected` | list | OpenSCAP rule IDs to exclude | `["content_rule_ensure_gdm_login_banner"]` |

**Validation Rules**:
- Every component must have a `label` and a non-empty `packages` list.
- At most **one** `openscap-*` component can be selected per blueprint (enforced by `tasks/components.yml`).
- Component packages **must not** include Linuxbrew/Homebrew packages (enforced by hardening assertions).

Sources: [roles/osbuild/defaults/main.yml#L85-L110](roles/osbuild/defaults/main.yml#L85-L110), [roles/osbuild/tasks/components.yml#L10-L20](roles/osbuild/tasks/components.yml#L10-L20), [roles/osbuild/tasks/components.yml#L70-L82](roles/osbuild/tasks/components.yml#L70-L82)

---

## Component Merging Logic

The merging process in `tasks/components.yml` **aggregates** all fields from selected components into **deduplicated lists**:

1. **Package Merging**:
   All `packages` from selected components are combined with `osbuild_extra_packages`, deduplicated, and sorted.
   ```yaml
   _osbuild_bp_packages: >-
     {{ (osbuild_blueprint_components | map('extract', _osbuild_bp_components, 'packages') | flatten | list
         + (osbuild_extra_packages | default([]))) | unique | list }}
   ```

2. **Service Merging**:
   All `services` are combined and deduplicated.
   ```yaml
   _osbuild_bp_services: >-
     {{ osbuild_blueprint_components | map('extract', _osbuild_bp_components)
        | map(attribute='services', default=[]) | flatten | unique | list }}
   ```

3. **Repository URL Merging**:
   Component `repo_urls` are combined with `osbuild_extra_repo_urls` and deduplicated.
   ```yaml
   osbuild_extra_repo_urls: >-
     {{ ((osbuild_extra_repo_urls | default([]))
         + (osbuild_blueprint_components | map('extract', _osbuild_bp_components)
            | map(attribute='repo_urls', default=[]) | flatten | list)) | unique | list }}
   ```

4. **Fragment Injection**:
   TOML fragments named in `fragment` fields are injected verbatim into the blueprint.

Sources: [roles/osbuild/tasks/components.yml#L35-L65](roles/osbuild/tasks/components.yml#L35-L65)

---

## Blueprint Rendering Pipeline

The **blueprint generation** occurs in `tasks/blueprint.yml` and follows this workflow:

```mermaid
flowchart TD
    A[Start] --> B{osbuild_blueprint_components\nempty?}
    B -->|No| C[Render from components]
    B -->|Yes| D[Copy static blueprint]
    C --> E[Load component files]
    E --> F[Validate required fields]
    F --> G[Merge component data]
    G --> H[Apply package pins]
    H --> I[Inject static frame]
    I --> J[Append firstboot files]
    J --> K[Inject Flathub remote]
    K --> L[Inject Rocky repo files]
    L --> M[Inject hardening files]
    M --> N[Inject kickstart]
    N --> O[Append sudoers]
    O --> P[TOML syntax check]
    P --> Q[Blueprint ready]
    D --> Q
```

**Key Steps**:
1. **Component Selection**: The intent's `components` array selects which component files to load.
2. **Frame Injection**: The static frame (e.g., `frames/workstation.toml`) provides non-composable settings like firewall rules and timezone.
3. **Firstboot Injection**: The 7-file first-login suite is appended to every blueprint.
4. **Hardening Injection**: OpenSCAP tailoring JSON and audit scripts are embedded as TOML literal strings.
5. **Kickstart Injection**: The installer kickstart is appended with disk layout and user credentials.

Sources: [roles/osbuild/tasks/blueprint.yml](roles/osbuild/tasks/blueprint.yml#L1-L414)

---

## Component Directory Structure

Components are organized by **target distribution**, **major version**, and **architecture**:

```
roles/osbuild/files/
├── fedora/
│   ├── 43/
│   │   └── x86_64/
│   │       ├── components/
│   │       │   ├── base.yml
│   │       │   ├── desktop.yml
│   │       │   ├── nvidia.yml
│   │       │   ├── syncopated.yml
│   │       │   └── ...
│   │       └── frames/
│   │           └── workstation.toml
│   └── 44/
│       └── x86_64/
│           ├── components/
│           │   ├── cosmic-desktop.yml
│           │   ├── gui-toolkit.yml
│           │   └── ...
│           └── frames/
│               ├── container.toml
│               └── workstation.toml
├── rocky/
│   ├── 9/
│   │   └── x86_64/
│   │       └── components/
│   │           ├── base.yml
│   │           └── ...
│   └── 10/
│       └── x86_64/
│           └── components/
│               ├── cuda-container.yml
│               ├── openscap-cis-l2-workstation.yml
│               └── ...
└── almalinux/
    └── 10/
        └── x86_64/
            └── components/
                ├── base.yml
                └── ...
```

**Cross-Distribution Components**:
- **Fedora**: `cosmic-desktop`, `sway`, `toolchain-runtimes`
- **Rocky/AlmaLinux**: `cuda-container`, `intel-oneapi`
- **All**: `base`, `desktop`, `development`, `nvidia`, `openscap-*`

Sources: [roles/osbuild/files/fedora/44/x86_64/components/](roles/osbuild/files/fedora/44/x86_64/components/), [roles/osbuild/files/rocky/10/x86_64/components/](roles/osbuild/files/rocky/10/x86_64/components/)

---

## Example: Workstation Blueprint Composition

To build a **Fedora 44 workstation** with **NVIDIA drivers** and **CIS hardening**, the intent selects:

```json
{
  "intent": {
    "name": "fedora-44-nvidia-cis",
    "distro": "fedora-44",
    "arch": "x86_64",
    "components": [
      "base",
      "anaconda",
      "gnome-desktop",
      "fonts",
      "audio",
      "multimedia",
      "desktop",
      "intel-graphics",
      "development",
      "containers-virt",
      "cockpit",
      "nvidia",
      "syncopated"
    ],
    "hardening": "cis-l2-workstation",
    "disk": { "size_gib": 512, "encrypt": true },
    "users": [{ "name": "developer", "gecos": "Developer" }],
    "locale": {
      "language": "en_US.UTF-8",
      "keyboard": "us",
      "timezone": "America/New_York"
    }
  }
}
```

**Resulting Blueprint Structure**:
1. **Packages**: Merged from all 13 components (~500+ packages).
2. **Services**: Combined from all components (`sshd`, `NetworkManager`, `firewalld`, `chronyd`, `input-remapper`, etc.).
3. **Repositories**: Fedora updates + RPM Fusion + NVIDIA CUDA + COPR (syncopated).
4. **Customizations**:
   - OpenSCAP tailoring from `hardening: cis-l2-workstation`.
   - NVIDIA kernel arguments and repository from `nvidia.yml`.
   - Flathub remote and firstboot files injected.

Sources: [roles/osbuild/files/fedora/44/x86_64/components/base.yml](roles/osbuild/files/fedora/44/x86_64/components/base.yml#L1-L97), [roles/osbuild/files/fedora/44/x86_64/components/nvidia.yml](roles/osbuild/files/fedora/44/x86_64/components/nvidia.yml#L1-L50), [roles/osbuild/files/fedora/44/x86_64/frames/workstation.toml](roles/osbuild/files/fedora/44/x86_64/frames/workstation.toml#L1-L50)

---

## Fragment System

Components can include **TOML fragments** that are injected verbatim into the blueprint. This allows components to define:

- **Custom repositories** (e.g., `nvidia.toml` for CUDA repos).
- **OpenSCAP tailoring** (e.g., `openscap-cis-l2-workstation.toml`).
- **Custom files** (e.g., `vscode.toml` for VS Code repository).

**Fragment Validation**:
- Every `fragment:` value in a component must name an existing `.toml` file in the same directory.
- Every `.toml` file in a components directory must be named by at least one component's `fragment:` field.
- Fragments must not contain `'''` (triple single quotes) as they are embedded in TOML literal strings.

**Example: NVIDIA Fragment**:
```toml
# roles/osbuild/files/fedora/44/x86_64/components/nvidia.toml
[[customizations.repositories]]
id = "nvidia-cuda"
name = "NVIDIA CUDA"
baseurls = ["https://developer.download.nvidia.com/compute/cuda/repos/fedora44/x86_64/"]
gpgcheck = true
gpgkeys = ["https://developer.download.nvidia.com/compute/cuda/repos/fedora44/x86_64/3bf863cc.pub"]
enabled = true
```

Sources: [roles/osbuild/files/fedora/44/x86_64/components/nvidia.toml](roles/osbuild/files/fedora/44/x86_64/components/nvidia.toml#L1-L25), [tests/test_component_fragments.py](tests/test_component_fragments.py#L1-L48)

---

## Package Parity Validation

The system enforces **package parity** between component-composed blueprints and the static blueprints they replaced. The test suite (`test_component_parity.py`) verifies that:

1. The **rendered package set** from components matches the **baseline package set** from static blueprints.
2. **Added packages** (e.g., `lld`, `jupyterlab`, `mpv`) are explicitly tracked in `ADDED_SINCE_BASELINE`.
3. **Cross-distribution consistency** is maintained (e.g., Fedora 43 vs. Rocky 9).

**Example Test Case**:
```python
PACKAGE_CASES = {
    "alma10-plain": ("almalinux-10.2", BASE_LIST + ["syncopated"], "almalinux-10-2-workstation"),
    "fedora43-nvidia": ("fedora-43", BASE_LIST + ["sway", "nvidia"], "fedora-workstation-43-nvidia"),
}
```

**Baseline Files**:
- `goals/component-files-only-tracker/baseline/almalinux-10-2-workstation.pkgs`
- `goals/component-files-only-tracker/baseline/fedora-workstation-43.pkgs`

Sources: [tests/test_component_parity.py](tests/test_component_parity.py#L1-L73), [goals/component-files-only-tracker/baseline/](goals/component-files-only-tracker/baseline/)

---

## OpenSCAP Hardening Integration

OpenSCAP hardening profiles are implemented as **special components** (`openscap-cis-l2-workstation`, `openscap-pci-dss`, `openscap-hipaa`). These components:

1. **Define OpenSCAP Tailoring**:
   - Include a `fragment:` pointing to a TOML file with `[customizations.openscap.json_tailoring]`.
   - Specify `profile_id` (e.g., `xccdf_org.ssgproject.content_profile_cis-l2-workstation`).

2. **Inject Audit Scripts**:
   - Include files like `syncopated-audit-check.service`, `syncopated-audit-check.timer`, and `syncopated-audit-notify.desktop`.

3. **Exclude Rules**:
   - Use `openscap_unselected` to exclude specific rules (e.g., `content_rule_ensure_gdm_login_banner`).

**Example: CIS L2 Workstation**:
```yaml
# roles/osbuild/files/rocky/10/x86_64/components/openscap-cis-l2-workstation.yml
label: "OpenSCAP CIS L2 Workstation Hardening"
packages:
  - "scap-security-guide"
  - "openscap-scanner"
fragment: openscap-cis-l2-workstation.toml
openscap_unselected:
  - "content_rule_ensure_gdm_login_banner"
```

Sources: [roles/osbuild/files/rocky/10/x86_64/components/openscap-cis-l2-workstation.yml](roles/osbuild/files/rocky/10/x86_64/components/openscap-cis-l2-workstation.yml#L1-L20), [roles/osbuild/files/rocky/10/x86_64/components/openscap-cis-l2-workstation.toml](roles/osbuild/files/rocky/10/x86_64/components/openscap-cis-l2-workstation.toml#L1-L10)

---
## Bootc Container Image Support

For **bootc container builds**, components can define:
- `flatpaks`: Flatpak IDs to install in the container.
- `bootc_repos`: Shell snippets to add repositories.
- `copr_repos`: COPR repositories to enable.

**Example: Desktop Component for Bootc**:
```yaml
# roles/osbuild/files/fedora/44/x86_64/components/desktop.yml
flatpaks:
  - "org.gnome.Extensions"
  - "com.discordapp.Discord"
  - "io.github.mikecb.darkman"
```

Sources: [roles/osbuild/files/fedora/44/x86_64/components/desktop.yml](roles/osbuild/files/fedora/44/x86_64/components/desktop.yml#L1-L56)

---
## Testing and Validation

The system includes **comprehensive tests** to ensure correctness:

| Test | Purpose | File |
|------|---------|------|
| `test_component_fragments.py` | Validates fragment naming and existence | [tests/test_component_fragments.py](tests/test_component_fragments.py#L1-L48) |
| `test_component_parity.py` | Validates package parity with baselines | [tests/test_component_parity.py](tests/test_component_parity.py#L1-L73) |
| `test_intent_parity.py` | Validates intent-based blueprints | [tests/test_intent_parity.py](tests/test_intent_parity.py#L1-L100) |
| `render.py` | Renders blueprints for testing | [tests/render.py](tests/render.py#L1-L35) |

**Key Assertions**:
- Every fragment file must be named by a component.
- Every component's `fragment:` must point to an existing file.
- Rendered packages must match baseline packages (modulo `ADDED_SINCE_BASELINE`).
- No Linuxbrew/Homebrew packages allowed in components.

Sources: [tests/test_component_fragments.py](tests/test_component_fragments.py#L1-L48), [tests/test_component_parity.py](tests/test_component_parity.py#L1-L73)

---
## Next Steps

- **For Build Configuration**: See [Essential Justfile Recipes](3-essential-justfile-recipes) to execute builds.
- **For Schema Validation**: See [Intent Schema and Validation Rules](8-intent-schema-and-validation-rules) to understand intent constraints.
- **For Hardening Details**: See [OpenSCAP Hardening Profiles (CIS, PCI-DSS, HIPAA)](10-openscap-hardening-profiles-cis-pci-dss-hipaa) for profile-specific rules.
- **For Disk Customization**: See [Disk Layout and Volume Sizing Logic](11-disk-layout-and-volume-sizing-logic) for storage configuration.