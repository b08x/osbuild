This page explains how the OSBuild system implements **repository cascading** (multi-source package resolution) and **component isolation** (modular package selection) to enable deterministic, composable image builds across Fedora, AlmaLinux, and Rocky Linux distributions.

---

## Architecture Overview

The system employs a **three-tier repository resolution hierarchy** with strict isolation boundaries between components:

1. **Base Distribution Repositories** (distro-specific)
2. **Common Sources** (shared across components)
3. **Component-Specific Repositories** (isolated per component)

```mermaid
graph TD
    A[Component Files] -->|repo_urls| B[Component-Specific Repos]
    A -->|packages| C[Package Lists]
    D[Distro Vars] -->|osbuild_repo| E[Base Repositories]
    F[Defaults] -->|osbuild_distro_sources_*| G[Common Sources]
    B --> H[Merged Extra Repos]
    E --> H
    G --> H
    H --> I[image-builder --extra-repo]
    C --> J[Blueprint Packages]
    J --> I
```

**Key Principle**: Each component declares its required repositories and packages in isolation. The build system merges these declarations while preserving repository precedence rules.

Sources: [roles/osbuild/tasks/components.yml](roles/osbuild/tasks/components.yml#L1-L82), [roles/osbuild/tasks/sources.yml](roles/osbuild/tasks/sources.yml#L1-L33), [roles/osbuild/defaults/main.yml](roles/osbuild/defaults/main.yml#L200-L230)

---

## Repository Cascading Mechanism

### Tier 1: Base Distribution Repositories
Each distribution family maintains its own repository definitions in dedicated variable files:

| Distribution | Variable File | Key Characteristics |
|--------------|---------------|---------------------|
| Fedora | `vars/Fedora.yml` | Uses `metalink` for base repos, `baseurl` for updates and third-party |
| AlmaLinux | `vars/AlmaLinux.yml` | CRB (CodeReady Builder) + EPEL topology |
| Rocky | `vars/Rocky.yml` | CRB + EPEL topology with Rocky-specific URLs |

**Repository Definition Schema**:
```yaml
osbuild_repo:
  <repo_name>:
    baseurl: "<repository_url>"
    metalink: "<metalink_url>"  # Alternative to baseurl
    gpgkey_url: "<key_url>"      # Supports file:// and https://
    check_gpg: true/false       # Enable GPG validation
```

**Fedora Example**:
```yaml
osbuild_repo:
  fedora:
    metalink: "https://mirrors.fedoraproject.org/metalink?repo=fedora-{{ _osbuild_distro_major_version }}&arch=x86_64"
    gpgkey_url: "file:///usr/share/distribution-gpg-keys/fedora/RPM-GPG-KEY-fedora-{{ _osbuild_distro_major_version }}-primary"
    check_gpg: true
  updates:
    baseurl: "https://mirror.cs.princeton.edu/pub/mirrors/fedora/linux/updates/{{ _osbuild_distro_major_version }}/Everything/x86_64/"
    gpgkey_url: "file:///usr/share/distribution-gpg-keys/fedora/RPM-GPG-KEY-fedora-{{ _osbuild_distro_major_version }}-primary"
    check_gpg: true
```

Sources: [roles/osbuild/vars/Fedora.yml](roles/osbuild/vars/Fedora.yml#L1-L96), [roles/osbuild/vars/AlmaLinux.yml](roles/osbuild/vars/AlmaLinux.yml#L1-L84), [roles/osbuild/vars/Rocky.yml](roles/osbuild/vars/Rocky.yml#L1-L113)

### Tier 2: Common Sources
Distribution-specific common source lists are defined in `defaults/main.yml`:

```yaml
osbuild_distro_sources_fedora:
  - updates
  - rpmfusion-free
  - rpmfusion-free-updates
  - rpmfusion-nonfree
  - rpmfusion-nonfree-updates
  - vscode
  - google-chrome
  - syncopated

osbuild_distro_sources_el:  # For AlmaLinux/Rocky
  - rocky-crb
  - rocky-plus
  - rocky-rt
  - epel
  - rpmfusion-free-updates
  - rpmfusion-nonfree-updates
  - vscode
  - google-chrome
  - syncopated
```

**Resolution Logic**:
```yaml
osbuild_sources: >-
  {{ []
     if ((ansible_distribution == 'Fedora') != (osbuild_target_distribution == 'Fedora'))
     else ((ansible_distribution == 'Fedora') | ternary(osbuild_distro_sources_fedora,
           osbuild_distro_sources_el)) }}
```

Sources: [roles/osbuild/defaults/main.yml](roles/osbuild/defaults/main.yml#L200-L230)

### Tier 3: Component-Specific Repositories
Each component file declares its required repositories via the `repo_urls` field:

**Example: NVIDIA Component (Fedora 44)**
```yaml
label: "NVIDIA proprietary driver, CUDA toolkit and container toolkit (negativo17)"
repo_urls:
  - "https://negativo17.org/repos/nvidia/fedora-44/x86_64/"
  - "https://nvidia.github.io/libnvidia-container/stable/rpm/x86_64"
packages:
  - "akmod-nvidia"
  - "cuda"
  - "nvidia-container-toolkit"
  # ... additional packages
```

**Example: Base Component (Fedora 44)**
```yaml
label: "Base system: kernel, networking, CLI tools, ansible runtime"
repo_urls:
  - "https://mirror.cs.princeton.edu/pub/mirrors/fedora/linux/updates/44/Everything/x86_64/"
  - "http://download1.rpmfusion.org/free/fedora/releases/44/Everything/x86_64/os/"
  - "http://download1.rpmfusion.org/free/fedora/updates/44/x86_64/"
  - "http://download1.rpmfusion.org/nonfree/fedora/releases/44/Everything/x86_64/os/"
  - "http://download1.rpmfusion.org/nonfree/fedora/updates/44/x86_64/"
```

Sources: [roles/osbuild/files/fedora/44/x86_64/components/nvidia.yml](roles/osbuild/files/fedora/44/x86_64/components/nvidia.yml#L1-L53), [roles/osbuild/files/fedora/44/x86_64/components/base.yml](roles/osbuild/files/fedora/44/x86_64/components/base.yml#L1-L97)

---

## Repository URL Resolution Pipeline

The system resolves repository URLs through a **three-stage cascading process**:

### Stage 1: Source Selection
```yaml
# tasks/sources.yml
- name: Build extra repository URLs from component sources
  ansible.builtin.set_fact:
    osbuild_extra_repo_urls: >-
      {%- set ns = namespace(urls=osbuild_extra_repo_urls | default([]) | list) -%}
      {%- for s in osbuild_sources -%}
      {%-   if s in osbuild_repo -%}
      {%-     if osbuild_repo[s].metalink is defined -%}
      {%-       set ns.urls = ns.urls + [osbuild_repo[s].metalink] -%}
      {%-     elif osbuild_repo[s].baseurl is defined -%}
      {%-       set ns.urls = ns.urls + [osbuild_repo[s].baseurl] -%}
      {%-     endif -%}
      {%-   endif -%}
      {%- endfor -%}
      {{ ns.urls | unique | list }}
```

### Stage 2: Component URL Aggregation
```yaml
# tasks/components.yml
osbuild_extra_repo_urls: >-
  {{ ((osbuild_extra_repo_urls | default([]))
      + (osbuild_blueprint_components | map('extract', _osbuild_bp_components)
         | map(attribute='repo_urls', default=[]) | flatten | list)) | unique | list }}
```

### Stage 3: Preflight Validation
The `repo_preflight.yml` task validates all repositories before build execution:

1. **Filter Metalink URLs**: Excludes URLs containing `?` (metalink URLs have no repodata directory)
2. **Fetch repomd.xml**: Verifies each repository's metadata is accessible
3. **Validate Referenced Files**: Checks that all files listed in repomd.xml are served by the repository
4. **Fail Fast**: Aborts if any repository is inconsistent

```yaml
# tasks/repo_preflight.yml
- name: Select repositories that can be checked
  ansible.builtin.set_fact:
    _osbuild_preflight_repos: >-
      {{ osbuild_extra_repo_urls | reject('search', '[?]')
         | map('regex_replace', '/+$', '') | unique | list }}

- name: Fetch repomd.xml of each extra repository
  ansible.builtin.uri:
    url: "{{ item }}/repodata/repomd.xml"
    return_content: true
    timeout: 60
  loop: "{{ _osbuild_preflight_repos }}"
```

Sources: [roles/osbuild/tasks/sources.yml](roles/osbuild/tasks/sources.yml#L1-L33), [roles/osbuild/tasks/components.yml](roles/osbuild/tasks/components.yml#L60-L82), [roles/osbuild/tasks/repo_preflight.yml](roles/osbuild/tasks/repo_preflight.yml#L1-L79)

---

## Component Isolation Principles

### Strict Isolation Boundaries
Each component file is **self-contained** and declares:

| Field | Purpose | Isolation Scope |
|-------|---------|-----------------|
| `label` | Human-readable name | Component metadata |
| `packages` | Package names to include | Component-specific |
| `repo_urls` | Repository URLs for depsolve | Component-specific |
| `services` | Systemd services to enable | Component-specific |
| `kernel_args` | Kernel command-line arguments | Component-specific |
| `fragment` | TOML fragment to append | Component-specific |
| `flatpaks` | Flatpak applications | bootc builds |
| `bootc_repos` | Repository snippets for bootc | bootc builds |
| `copr_repos` | COPR repositories | bootc builds |
| `user_groups` | Supplementary user groups | Component-specific |
| `openscap_unselected` | OpenSCAP rule exclusions | Component-specific |

**Validation Rules**:
1. Each component must have a `label` and non-empty `packages` list
2. At most one `openscap-*` component may be selected (OpenSCAP tailoring limitation)
3. No component may include Linuxbrew/Homebrew packages (DNF-only policy)

```yaml
# tasks/components.yml
- name: Assert component files have the required fields
  ansible.builtin.assert:
    that:
      - _osbuild_bp_components[item] is mapping
      - _osbuild_bp_components[item].packages | default([]) | length > 0
      - _osbuild_bp_components[item].label is defined
    fail_msg: "{{ osbuild_components_dir }}/{{ item }}.yml needs a label and a non-empty packages list"

- name: Assert at most one openscap-* component is selected
  ansible.builtin.assert:
    that: osbuild_blueprint_components | select('match', '^openscap-') | list | length <= 1
    fail_msg: >-
      Each openscap-* component declares [customizations.openscap], which
      image-builder accepts once per blueprint.

- name: Assert no component includes Linuxbrew or Homebrew packages
  ansible.builtin.assert:
    that:
      - _linuxbrew_pkgs | length == 0
    fail_msg: >-
      Component packages must not include Linuxbrew/Homebrew packages.
      Found: {{ _linuxbrew_pkgs | join(', ') }}.
      Linuxbrew is a Layer 2 (yadm) concern; the image uses DNF only.
```

Sources: [roles/osbuild/tasks/components.yml](roles/osbuild/tasks/components.yml#L15-L45)

### Component File Structure
Components are organized in a **distribution-major-architecture** hierarchy:

```
files/
├── fedora/
│   └── 44/
│       └── x86_64/
│           └── components/
│               ├── base.yml
│               ├── nvidia.yml
│               ├── syncopated.yml
│               └── ...
├── almalinux/
│   └── 10/
│       └── x86_64/
│           └── components/
│               ├── base.yml
│               └── ...
└── rocky/
    └── 10/
        └── x86_64/
            └── components/
                ├── base.yml
                └── ...
```

**Component Selection**:
```yaml
# defaults/main.yml
osbuild_blueprint_components: []
osbuild_components_dir: >-
  {{ osbuild_target_distribution | lower }}/{{ _osbuild_distro_major_version }}/{{ osbuild_arch }}/components
```

Sources: [roles/osbuild/defaults/main.yml](roles/osbuild/defaults/main.yml#L230-L250)

### Package Merging Logic
The system merges component data while preserving isolation:

```yaml
# tasks/components.yml
- name: Merge component data
  ansible.builtin.set_fact:
    _osbuild_bp_packages: >-
      {{ (osbuild_blueprint_components | map('extract', _osbuild_bp_components, 'packages') | flatten | list
          + (osbuild_extra_packages | default([]))) | unique | list }}
    _osbuild_bp_services: >-
      {{ osbuild_blueprint_components | map('extract', _osbuild_bp_components)
         | map(attribute='services', default=[]) | flatten | unique | list }}
    _osbuild_bp_kernel_args: >-
      {{ osbuild_blueprint_components | map('extract', _osbuild_bp_components)
         | map(attribute='kernel_args', default=[]) | flatten | unique | list }}
    # ... additional fields
```

**Key Characteristics**:
- **Unique Deduplication**: All lists are deduplicated using `| unique`
- **Order Preservation**: First occurrence wins (deterministic ordering)
- **Additive Merging**: Components contribute to shared lists without overwriting

Sources: [roles/osbuild/tasks/components.yml](roles/osbuild/tasks/components.yml#L45-L75)

---

## GPG Key Management

The system implements a **secure GPG key fetching and validation pipeline**:

### Key Resolution Strategy
1. **Prefer Bundled Keys**: Use `file://` URLs to `/usr/share/distribution-gpg-keys/` when available
2. **Remote Fetch**: Use `https://` URLs for keys not bundled with the distribution
3. **No Validation**: Omit `gpgkey_url` for repos with `check_gpg: false`

```yaml
# vars/Fedora.yml
osbuild_repo:
  fedora:
    gpgkey_url: "file:///usr/share/distribution-gpg-keys/fedora/RPM-GPG-KEY-fedora-{{ _osbuild_distro_major_version }}-primary"
    check_gpg: true
  antigravity-rpm:
    check_gpg: false  # No gpgkey_url
```

### Key Fetching Pipeline
```yaml
# tasks/repo_keys.yml
- name: Fetch gpgkey for each repository
  ansible.builtin.get_url:
    url: "{{ item.value.gpgkey_url }}"
    dest: "{{ osbuild_gpgkey_cache_dir }}/{{ item.key }}.gpg"
    mode: "0644"
    timeout: 30
    validate_certs: true
  loop: "{{ osbuild_repo | dict2items }}"
  when:
    - item.value.gpgkey_url is defined
    - item.value.gpgkey_url | length > 0
    - item.value.check_gpg | default(true)

- name: Assert gpgkey contains valid PGP markers
  ansible.builtin.assert:
    that:
      - (item.content | b64decode) is search('-----BEGIN PGP PUBLIC KEY BLOCK-----')
      - (item.content | b64decode) is search('-----END PGP PUBLIC KEY BLOCK-----')
    fail_msg: "Fetched gpgkey for '{{ item.item.key }}' is malformed or missing PGP markers"
```

**Host-Target Matching**:
The GPG key fetching only runs when the build host's distribution family matches the target's:
```yaml
_osbuild_host_matches_target: >-
  {{ (ansible_distribution == 'Fedora') == (osbuild_target_distribution == 'Fedora') }}
```

Sources: [roles/osbuild/tasks/repo_keys.yml](roles/osbuild/tasks/repo_keys.yml#L1-L130)

---

## Build Mode Considerations

### Traditional ISO Builds
- **Repository Cascading**: All tiers (base, common, component) are merged into `--extra-repo`
- **Preflight Checks**: Repository validation runs before blueprint generation
- **Blueprint Generation**: Components are merged into a single TOML blueprint

### Bootc Container Image Builds
- **Repository Isolation**: Component `bootc_repos` are rendered as shell snippets in the container image
- **No Preflight**: Repository preflight checks are skipped (`osbuild_resolved_build_mode != 'bootc_image'`)
- **Fragment Injection**: Component fragments are appended to the blueprint

```yaml
# tasks/main.yml
- name: Check extra repositories are consistent
  ansible.builtin.import_tasks: repo_preflight.yml
  when:
    - osbuild_repo_preflight | bool
    - osbuild_resolved_build_mode != 'bootc_image'
```

Sources: [roles/osbuild/tasks/main.yml](roles/osbuild/tasks/main.yml#L100-L110)

---

## Cross-Distribution Considerations

### Fedora vs EL Family
| Aspect | Fedora | AlmaLinux/Rocky |
|--------|--------|-----------------|
| Base Repos | `fedora`, `updates` | `rocky-baseos`, `rocky-appstream`, `rocky-crb` |
| Third-Party | RPM Fusion (free/nonfree) | RPM Fusion EL (updates-only) + EPEL |
| NVIDIA | negativo17 Fedora repos | negativo17 EPEL repos |
| CUDA | Fedora-specific URLs | EL-specific URLs |

**Example: NVIDIA Repository URLs by Distribution**
| Distribution | Major Version | NVIDIA Repository URL |
|--------------|---------------|------------------------|
| Fedora | 44 | `https://negativo17.org/repos/nvidia/fedora-44/x86_64/` |
| AlmaLinux | 10 | `https://negativo17.org/repos/nvidia/epel-10/x86_64/` |
| Rocky | 10 | `https://negativo17.org/repos/nvidia/epel-10/x86_64/` |

Sources: [roles/osbuild/files/fedora/44/x86_64/components/nvidia.yml](roles/osbuild/files/fedora/44/x86_64/components/nvidia.yml#L7-L8), [roles/osbuild/files/almalinux/10/x86_64/components/nvidia.yml](roles/osbuild/files/almalinux/10/x86_64/components/nvidia.yml#L7-L8), [roles/osbuild/files/rocky/10/x86_64/components/nvidia.yml](roles/osbuild/files/rocky/10/x86_64/components/nvidia.yml#L7-L8)

### Cross-Family Builds
When building an EL image on a Fedora host (or vice versa):
- **Common Sources**: `osbuild_sources` is set to `[]` (empty list)
- **Component Repositories**: Components must declare all required `repo_urls` explicitly
- **GPG Keys**: Key fetching is skipped (host-target mismatch)

```yaml
osbuild_sources: >-
  {{ []
     if ((ansible_distribution == 'Fedora') != (osbuild_target_distribution == 'Fedora'))
     else ((ansible_distribution == 'Fedora') | ternary(osbuild_distro_sources_fedora,
           osbuild_distro_sources_el)) }}
```

Sources: [roles/osbuild/defaults/main.yml](roles/osbuild/defaults/main.yml#L220-L230)

---

## Validation and Safety Mechanisms

### Repository Preflight
The `repo_preflight.yml` task implements **proactive repository validation**:

1. **Metalink Exclusion**: Skips URLs containing `?` (metalink URLs)
2. **repomd.xml Fetch**: Verifies repository metadata accessibility
3. **File Existence Check**: Validates that all files referenced in repomd.xml are served
4. **Retry Logic**: 3 retries with 2-second delay for transient failures
5. **Detailed Reporting**: Lists all failing repositories in error messages

```yaml
- name: Assert every extra repository is consistent
  ansible.builtin.assert:
    that:
      - _osbuild_preflight_bad_repomd | length == 0
      - _osbuild_preflight_bad_files | length == 0
    fail_msg: |-
      An extra repository is unusable for depsolve. Retry later, or set
      osbuild_repo_preflight: false to skip this check.
      {% for r in _osbuild_preflight_bad_repomd %}
      - {{ r }}/repodata/repomd.xml is not downloadable
      {% endfor %}
      {% for f in _osbuild_preflight_bad_files %}
      - {{ f }} is listed in repomd.xml but not served
      {% endfor %}
```

### Component Validation
The system enforces **component file integrity**:

1. **Required Fields**: Each component must have `label` and non-empty `packages`
2. **OpenSCAP Limitation**: At most one `openscap-*` component can be selected
3. **Package Policy**: No Linuxbrew/Homebrew packages allowed
4. **File Existence**: Component files must exist and be valid YAML

Sources: [roles/osbuild/tasks/repo_preflight.yml](roles/osbuild/tasks/repo_preflight.yml#L60-L79), [roles/osbuild/tasks/components.yml](roles/osbuild/tasks/components.yml#L15-L45)

---

## Blueprint Generation

The merged component data is rendered into a **TOML blueprint** using the `blueprint-components.toml.j2` template:

```toml
# Generated by the osbuild role from components: base, nvidia, syncopated
name = "custom"
description = "Custom Workstation"
version = "1.0.0"
distro = "fedora-44"

packages = [
    { name = "kernel", version = "*" },
    { name = "akmod-nvidia", version = "*" },
    { name = "yadm", version = "*" },
    # ... all merged packages
]

[customizations]
hostname = "workstation"

[customizations.kernel]
append = "rd.driver.blacklist=nouveau modprobe.blacklist=nouveau nvidia-drm.modeset=1"

[customizations.services]
enabled = [
    "sshd",
    "NetworkManager",
    "nvidia-cdi-refresh"
]

# --- component fragment: nvidia.toml ---
# [Content of nvidia.toml fragment]

# --- component fragment: syncopated.toml ---
# [Content of syncopated.toml fragment]
```

**Fragment Injection**:
Each component's `fragment` field specifies a TOML file that is appended verbatim to the blueprint. This allows components to inject custom configurations without modifying the core blueprint structure.

Sources: [roles/osbuild/templates/blueprint-components.toml.j2](roles/osbuild/templates/blueprint-components.toml.j2#L1-L53)

---

## Practical Examples

### Example 1: Building a Fedora 44 Workstation with NVIDIA Support
**Component Selection**:
```yaml
osbuild_blueprint_components:
  - base
  - nvidia
  - syncopated
  - desktop
```

**Repository Resolution**:
1. **Base Component**: Adds Fedora updates and RPM Fusion repos
2. **NVIDIA Component**: Adds negativo17 NVIDIA and container toolkit repos
3. **Syncopated Component**: Adds COPR repo for syncopated packages
4. **Common Sources**: Adds vscode, google-chrome repos

**Resulting Repositories**:
```
https://mirrors.fedoraproject.org/metalink?repo=fedora-44&arch=x86_64
https://mirror.cs.princeton.edu/pub/mirrors/fedora/linux/updates/44/Everything/x86_64/
http://download1.rpmfusion.org/free/fedora/releases/44/Everything/x86_64/os/
http://download1.rpmfusion.org/free/fedora/updates/44/x86_64/
http://download1.rpmfusion.org/nonfree/fedora/releases/44/Everything/x86_64/os/
http://download1.rpmfusion.org/nonfree/fedora/updates/44/x86_64/
https://negativo17.org/repos/nvidia/fedora-44/x86_64/
https://nvidia.github.io/libnvidia-container/stable/rpm/x86_64
https://download.copr.fedorainfracloud.org/results/b08x/syncopated/fedora-44-x86_64/
https://packages.microsoft.com/yumrepos/vscode
http://dl.google.com/linux/chrome/rpm/stable/x86_64
```

### Example 2: Building an AlmaLinux 10 Server with Hardening
**Component Selection**:
```yaml
osbuild_blueprint_components:
  - base
  - openscap-cis-l2-workstation
  - cockpit
```

**Repository Resolution**:
1. **Base Component**: Adds AlmaLinux BaseOS, AppStream, CRB repos
2. **OpenSCAP Component**: No additional repos (uses base repos)
3. **Cockpit Component**: No additional repos (uses base repos)
4. **Common Sources**: Adds EPEL, RPM Fusion EL updates

**Resulting Repositories**:
```
https://repo.almalinux.org/almalinux/10/BaseOS/x86_64/os/
https://repo.almalinux.org/almalinux/10/AppStream/x86_64/os/
https://repo.almalinux.org/almalinux/10/CRB/x86_64/os/
https://mirror.us.leaseweb.net/epel/10/Everything/x86_64/
http://download1.rpmfusion.org/free/el/updates/10/x86_64/
http://download1.rpmfusion.org/nonfree/el/updates/10/x86_64/
```

---

## Troubleshooting

### Common Issues and Solutions

| Issue | Root Cause | Solution |
|-------|------------|----------|
| **Repository preflight fails** | Repository is down or misconfigured | Set `osbuild_repo_preflight: false` to skip checks, or fix the repository |
| **GPG key not found** | Missing `distribution-gpg-keys` package | Install `distribution-gpg-keys` on the build host |
| **Component file missing** | Incorrect component name or path | Verify component exists in `files/<distro>/<major>/<arch>/components/` |
| **Package not found** | Package not in any enabled repository | Add the required repository to the component's `repo_urls` |
| **OpenSCAP conflict** | Multiple `openscap-*` components selected | Select only one OpenSCAP component |
| **Cross-family build fails** | Common sources empty, components missing repos | Ensure all components declare required `repo_urls` |

**Debugging Commands**:
```bash
# Check repository preflight status
ansible-playbook playbooks/build.yml -e osbuild_repo_preflight=true -v

# List all resolved repositories
ansible-playbook playbooks/build.yml -e osbuild_only_generate=true -v | grep "Repository sources"

# Validate component files
ansible-playbook playbooks/build.yml -e osbuild_blueprint_components='["base","nvidia"]' --syntax-check
```

Sources: [roles/osbuild/tasks/repo_preflight.yml](roles/osbuild/tasks/repo_preflight.yml#L1-L79), [roles/osbuild/tasks/components.yml](roles/osbuild/tasks/components.yml#L1-L82)

---

## Next Steps

For a deeper understanding of how repository cascading integrates with the broader build system:

- **[Component-Based Blueprint Composition](9-component-based-blueprint-composition)**: Learn how components are structured and selected
- **[Intent Schema and Validation Rules](8-intent-schema-and-validation-rules)**: Understand the validation framework for build intents
- **[Traditional ISO Builds](12-traditional-iso-builds)**: See how repository cascading works in ISO build mode
- **[Bootc Container Image Builds](13-bootc-container-image-builds)**: Explore repository handling in bootc mode