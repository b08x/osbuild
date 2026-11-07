This page defines the rules, patterns, and constraints for editing **component files** in the OSBuild project. Component files are the building blocks of blueprints, specifying packages, services, repositories, and customizations for image builds. Adherence to these rules ensures consistency, validation, and successful image generation.

---

## Overview of Component Files
Component files are **YAML-based** definitions that describe a logical grouping of packages, services, repositories, and customizations for a specific use case (e.g., `base`, `nvidia`, `gnome-desktop`). They are organized by **distribution**, **major version**, and **architecture** in the following directory structure:

```
roles/osbuild/files/
├── <distro>          # e.g., fedora, almalinux, rocky
│   ├── <major>       # e.g., 43, 44, 9, 10
│   │   └── <arch>    # e.g., x86_64
│   │       └── components/
│   │           ├── base.yml
│   │           ├── nvidia.yml
│   │           ├── nvidia.toml   # TOML fragment
│   │           └── ...
```

**Key Concepts**:
- **YAML Component Files**: Define metadata (e.g., `label`, `packages`), services, kernel arguments, and references to TOML fragments.
- **TOML Fragments**: Used for advanced customizations (e.g., `[customizations.files]`, `[customizations.repositories]`) that cannot be expressed in YAML.
- **Validation**: Component files are validated for structure, naming, and content constraints.

Sources: [playbooks/osbuild.yml#L40-L60](playbooks/osbuild.yml#L40-L60), [roles/osbuild/files/fedora/43/x86_64/components/](roles/osbuild/files/fedora/43/x86_64/components/)

---

## File Structure and Naming Rules
### Directory Layout
Component files are stored in a **hierarchical directory structure** based on:
1. **Distribution** (e.g., `fedora`, `almalinux`, `rocky`).
2. **Major Version** (e.g., `43`, `44`, `9`, `10`).
3. **Architecture** (e.g., `x86_64`).

Example:
```
roles/osbuild/files/fedora/43/x86_64/components/base.yml
roles/osbuild/files/almalinux/10/x86_64/components/syncopated.yml
```

Sources: [playbooks/osbuild.yml#L40-L60](playbooks/osbuild.yml#L40-L60), [roles/osbuild/files/](roles/osbuild/files/)

---

### File Naming Constraints
| Rule | Description | Example |
|------|-------------|---------|
| **Component File Extension** | Must use `.yml` for YAML-based components. | `base.yml`, `nvidia.yml` |
| **Fragment File Extension** | Must use `.toml` for TOML fragments. | `nvidia.toml`, `syncopated.toml` |
| **Component Name Pattern** | Must match `^(?!openscap-)[a-z0-9][a-z0-9-]*$` (lowercase alphanumeric, hyphens allowed, cannot start with `openscap-`). | `base`, `nvidia`, `gnome-desktop` |
| **Fragment Reference** | A YAML component's `fragment` field must point to an existing `.toml` file in the same directory. | `fragment: nvidia.toml` |

**Validation**:
- Every TOML fragment **must** be referenced by at least one YAML component file.
- Every `fragment` value in a YAML file **must** point to an existing TOML file.

Sources: [schema/intent.schema.json#L30-L35](schema/intent.schema.json#L30-L35), [tests/test_component_fragments.py#L10-L48](tests/test_component_fragments.py#L10-L48)

---

## YAML Component File Rules
### Required Fields
Every YAML component file **must** define the following fields:

| Field | Type | Description | Example |
|-------|------|-------------|---------|
| `label` | String | Human-readable description of the component. | `"Base system: kernel, networking, CLI tools, ansible runtime"` |
| `packages` | List | Non-empty list of packages to install. Supports `@comps` groups (e.g., `@headless-management`). | `["bash", "kernel", "@system-tools"]` |

Sources: [roles/osbuild/tasks/components.yml#L10-L20](roles/osbuild/tasks/components.yml#L10-L20), [roles/osbuild/files/fedora/43/x86_64/components/base.yml#L1-L10](roles/osbuild/files/fedora/43/x86_64/components/base.yml#L1-L10)

---

### Optional Fields
YAML component files **may** define the following fields:

| Field | Type | Description | Example |
|-------|------|-------------|---------|
| `services` | List | List of services to enable. | `["sshd", "NetworkManager", "firewalld"]` |
| `kernel_args` | List | List of kernel arguments. | `["rd.driver.blacklist=nouveau", "nvidia-drm.modeset=1"]` |
| `repo_urls` | List | List of repository URLs for the component. | `["http://download1.rpmfusion.org/free/fedora/releases/43/Everything/x86_64/os/"]` |
| `fragment` | String | Name of a TOML fragment file to inject verbatim into the blueprint. | `nvidia.toml` |
| `flatpaks` | List | List of Flatpak packages to install. | `["org.gnome.Calculator"]` |
| `bootc_repos` | List | List of bootc repository configurations (as shell commands or TOML snippets). | See [nvidia.yml#L20-L30](roles/osbuild/files/fedora/43/x86_64/components/nvidia.yml#L20-L30) |
| `openscap_unselected` | List | List of OpenSCAP rules to exclude. | `["xccdf_org.ssgproject.content_rule_accounts_password_minlen_login_defs"]` |
| `copr_repos` | List | List of COPR repository configurations. | `["@copr/copr.repo"]` |

Sources: [roles/osbuild/tasks/components.yml#L25-L50](roles/osbuild/tasks/components.yml#L25-L50), [roles/osbuild/files/fedora/43/x86_64/components/nvidia.yml](roles/osbuild/files/fedora/43/x86_64/components/nvidia.yml)

---

### Validation Rules for YAML Components
1. **Non-Empty Packages List**:
   Every component must define at least one package in the `packages` field.
   Sources: [roles/osbuild/tasks/components.yml#L15-L20](roles/osbuild/tasks/components.yml#L15-L20)

2. **No Linuxbrew/Homebrew Packages**:
   Components must **not** include packages matching `linuxbrew`, `homebrew`, or `brew-cask`.
   Sources: [roles/osbuild/tasks/components.yml#L70-L82](roles/osbuild/tasks/components.yml#L70-L82)

3. **At Most One OpenSCAP Component**:
   Only **one** `openscap-*` component can be selected per blueprint.
   Sources: [roles/osbuild/tasks/components.yml#L22-L28](roles/osbuild/tasks/components.yml#L22-L28)

4. **Valid YAML Structure**:
   Component files must be valid YAML mappings (dictionaries).
   Sources: [roles/osbuild/tasks/components.yml#L10-L15](roles/osbuild/tasks/components.yml#L10-L15)

---

## TOML Fragment File Rules
### Purpose
TOML fragments are used for **advanced customizations** that cannot be expressed in YAML, such as:
- `[customizations.files]`: Files to create (e.g., scripts, systemd services).
- `[customizations.repositories]`: Custom repositories.
- `[customizations.services]`: Service configurations.

Sources: [roles/osbuild/files/fedora/43/x86_64/components/nvidia.toml](roles/osbuild/files/fedora/43/x86_64/components/nvidia.toml)

---

### Structure
TOML fragments use **TOML arrays of tables** to define customizations. Example:
```toml
[[customizations.files]]
path = "/usr/local/bin/example.sh"
mode = "0755"
data = """
#!/bin/bash
echo "Hello, World!"
"""

[[customizations.repositories]]
id = "example-repo"
name = "Example Repository"
baseurls = ["https://example.com/repo/"]
gpgcheck = true
```

Sources: [roles/osbuild/files/fedora/43/x86_64/components/nvidia.toml#L1-L95](roles/osbuild/files/fedora/43/x86_64/components/nvidia.toml#L1-L95)

---

### Validation Rules for TOML Fragments
1. **Fragment Reference**:
   Every TOML fragment **must** be referenced by at least one YAML component file via the `fragment` field.
   Sources: [tests/test_component_fragments.py#L30-L40](tests/test_component_fragments.py#L30-L40)

2. **File Existence**:
   Every `fragment` value in a YAML file **must** point to an existing TOML file in the same directory.
   Sources: [tests/test_component_fragments.py#L40-L48](tests/test_component_fragments.py#L40-L48)

3. **Verbatim Injection**:
   TOML fragments are injected **verbatim** into the blueprint TOML file. Ensure fragments are valid TOML and do not conflict with other customizations.
   Sources: [roles/osbuild/templates/blueprint-components.toml.j2#L30-L40](roles/osbuild/templates/blueprint-components.toml.j2#L30-L40)

---

## Package Rules
### Package Naming
- **RPM Packages**: Standard package names (e.g., `bash`, `kernel`, `ansible`).
- **Comps Groups**: Groups prefixed with `@` (e.g., `@headless-management`, `@system-tools`).
- **Flatpak Packages**: Defined in the `flatpaks` field of a YAML component.

Sources: [roles/osbuild/files/fedora/43/x86_64/components/base.yml#L20-L96](roles/osbuild/files/fedora/43/x86_64/components/base.yml#L20-L96)

---

### Package Parity
- Component lists **must** reproduce the exact package sets from the original static blueprints.
- Any intentional additions must be documented in `ADDED_SINCE_BASELINE` (see `tests/test_component_parity.py`).
- Run `pytest tests/test_component_parity.py` to validate package parity.

Sources: [tests/test_component_parity.py#L10-L73](tests/test_component_parity.py#L10-L73)

---
## Repository Rules
### Repository URLs
- Defined in the `repo_urls` field of a YAML component.
- Can also be defined in TOML fragments via `[customizations.repositories]`.
- Must be valid URLs (e.g., `http://download1.rpmfusion.org/free/fedora/releases/43/Everything/x86_64/os/`).

Sources: [roles/osbuild/files/fedora/43/x86_64/components/base.yml#L10-L15](roles/osbuild/files/fedora/43/x86_64/components/base.yml#L10-L15), [roles/osbuild/files/fedora/43/x86_64/components/nvidia.toml#L60-L95](roles/osbuild/files/fedora/43/x86_64/components/nvidia.toml#L60-L95)

---
### Bootc Repositories
- Defined in the `bootc_repos` field as shell commands or TOML snippets.
- Used for bootc container image builds.

Sources: [roles/osbuild/files/fedora/43/x86_64/components/nvidia.yml#L20-L30](roles/osbuild/files/fedora/43/x86_64/components/nvidia.yml#L20-L30)

---
## Service Rules
### Service Naming
- Services must be valid systemd service names (e.g., `sshd`, `NetworkManager`).
- Defined in the `services` field of a YAML component.

Sources: [roles/osbuild/files/fedora/43/x86_64/components/base.yml#L17-L20](roles/osbuild/files/fedora/43/x86_64/components/base.yml#L17-L20)

---
### Service Injection
- Services can also be defined in TOML fragments via `[customizations.services]`.

Sources: [roles/osbuild/files/fedora/43/x86_64/components/nvidia.toml#L20-L40](roles/osbuild/files/fedora/43/x86_64/components/nvidia.toml#L20-L40)

---
## Kernel Argument Rules
- Defined in the `kernel_args` field of a YAML component.
- Must be valid kernel arguments (e.g., `rd.driver.blacklist=nouveau`).

Sources: [roles/osbuild/files/fedora/43/x86_64/components/nvidia.yml#L15-L20](roles/osbuild/files/fedora/43/x86_64/components/nvidia.yml#L15-L20)

---
## OpenSCAP Rules
- Only **one** `openscap-*` component can be selected per blueprint.
- OpenSCAP components must define `[customizations.openscap]` in their TOML fragments.

Sources: [roles/osbuild/tasks/components.yml#L22-L28](roles/osbuild/tasks/components.yml#L22-L28)

---
## Mermaid Diagram: Component File Relationships
```mermaid
graph TD
    A[YAML Component File] -->|Defines| B[label, packages, services, etc.]
    A -->|References| C[TOML Fragment]
    C -->|Injected into| D[Blueprint TOML]
    B -->|Merged into| D
    D -->|Validated by| E[Package Parity Tests]
    D -->|Validated by| F[Fragment Tests]
    D -->|Validated by| G[Schema Validation]
```

---
## Example: Creating a Component File
### Step 1: Create a YAML Component File
Create a new file at:
`roles/osbuild/files/fedora/44/x86_64/components/example.yml`

```yaml
# SPDX-License-Identifier: MIT-0
---
label: "Example component for testing"
packages:
  - "example-package"
  - "@example-group"
services:
  - "example-service"
kernel_args:
  - "example_kernel_arg=value"
repo_urls:
  - "https://example.com/repo/"
fragment: example.toml
```

Sources: [roles/osbuild/files/fedora/43/x86_64/components/base.yml](roles/osbuild/files/fedora/43/x86_64/components/base.yml)

---
### Step 2: Create a TOML Fragment (Optional)
Create a new file at:
`roles/osbuild/files/fedora/44/x86_64/components/example.toml`

```toml
[[customizations.files]]
path = "/usr/local/bin/example.sh"
mode = "0755"
data = """
#!/bin/bash
echo "Example script"
"""

[[customizations.repositories]]
id = "example-repo"
name = "Example Repository"
baseurls = ["https://example.com/repo/"]
gpgcheck = true
```

Sources: [roles/osbuild/files/fedora/43/x86_64/components/nvidia.toml](roles/osbuild/files/fedora/43/x86_64/components/nvidia.toml)

---
### Step 3: Validate
Run the following commands to validate your component files:
```bash
# Validate fragment references
pytest tests/test_component_fragments.py

# Validate package parity
pytest tests/test_component_parity.py
```

Sources: [tests/test_component_fragments.py](tests/test_component_fragments.py), [tests/test_component_parity.py](tests/test_component_parity.py)

---
## Tools for Validation
| Tool | Purpose | Command |
|------|---------|---------|
| **Fragment Validation** | Ensures all TOML fragments are referenced by YAML components and vice versa. | `pytest tests/test_component_fragments.py` |
| **Package Parity Validation** | Ensures component lists reproduce the exact package sets from static blueprints. | `pytest tests/test_component_parity.py` |
| **Intent Schema Validation** | Validates intent files against the schema (indirectly affects components). | See [Validating Intents Against Schema](5-validating-intents-against-schema) |

Sources: [tests/test_component_fragments.py](tests/test_component_fragments.py), [tests/test_component_parity.py](tests/test_component_parity.py)

---
## Common Pitfalls and How to Avoid Them
| Pitfall | Description | Solution |
|---------|-------------|----------|
| **Missing `label` or `packages`** | YAML component files must define `label` and `packages`. | Add the required fields. |
| **Empty `packages` List** | The `packages` list must not be empty. | Add at least one package. |
| **Invalid Fragment Reference** | A `fragment` field points to a non-existent TOML file. | Ensure the TOML file exists in the same directory. |
| **Orphaned TOML Fragment** | A TOML fragment is not referenced by any YAML component. | Reference the fragment in a YAML component or remove it. |
| **Linuxbrew/Homebrew Packages** | Components include `linuxbrew`, `homebrew`, or `brew-cask` packages. | Remove the offending packages. |
| **Multiple OpenSCAP Components** | More than one `openscap-*` component is selected. | Select only one OpenSCAP component per blueprint. |

Sources: [roles/osbuild/tasks/components.yml#L10-L82](roles/osbuild/tasks/components.yml#L10-L82)

---
## Next Steps
- For **intent validation**, see: [Validating Intents Against Schema](5-validating-intents-against-schema)
- For **testing strategies**, see: [Testing Strategy (BATS, RSpec, Cucumber, pytest)](22-testing-strategy-bats-rspec-cucumber-pytest)
- For **blueprint composition**, see: [Component-Based Blueprint Composition](9-component-based-blueprint-composition)