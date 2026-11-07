The **Component Tracker** is a Python-based command-line and TUI tool (`scripts/package_tracker.py`) that manages packages across **component files** in the OSBuild ecosystem. These component files (located in `roles/osbuild/files/<distro>/<major>/<arch>/components/`) define reusable package collections for blueprint composition, enabling modular and maintainable package management across distributions, versions, and architectures.

## Architecture Overview

The Component Tracker operates on a **three-tier hierarchy**:
1. **Targets**: A combination of `<distro>/<major>/<arch>` (e.g., `rocky/10/x86_64`, `fedora/44/x86_64`)
2. **Components**: YAML files (e.g., `base.yml`, `nvidia.yml`) containing package lists, repository URLs, services, and kernel arguments
3. **Packages**: Individual RPM packages or comps groups (e.g., `@system-tools`, `nvidia-driver`)

```mermaid
graph TD
    A[Repository Root] --> B[roles/osbuild/files/]
    B --> C[rocky/10/x86_64/components/]
    B --> D[fedora/44/x86_64/components/]
    C --> E[base.yml]
    C --> F[nvidia.yml]
    D --> G[base.yml]
    D --> H[desktop.yml]
    E --> I[Packages: bash, zsh, kernel]
    F --> J[Packages: nvidia-driver, cuda]
    G --> K[Packages: bash, zsh, ansible]
```

Sources: [scripts/package_tracker.py](scripts/package_tracker.py#L1-L30)

## Component File Structure

Each component file follows a standardized YAML format with the following fields:

| Field | Purpose | Example |
|-------|---------|---------|
| `label` | Human-readable description | `"Base system: kernel, networking, CLI tools"` |
| `repo_urls` | Additional repositories for package resolution | `["https://mirror.us.leaseweb.net/epel/10/Everything/x86_64"]` |
| `services` | System services to enable | `["sshd", "NetworkManager"]` |
| `kernel_args` | Kernel command-line arguments | `["rd.driver.blacklist=nouveau"]` |
| `packages` | List of packages to include | `["bash", "zsh", "@system-tools"]` |
| `fragment` | Associated TOML fragment file | `nvidia.toml` |

Sources: [roles/osbuild/files/rocky/10/x86_64/components/base.yml](roles/osbuild/files/rocky/10/x86_64/components/base.yml#L1-L86), [roles/osbuild/files/rocky/10/x86_64/components/nvidia.yml](roles/osbuild/files/rocky/10/x86_64/components/nvidia.yml#L1-L55)

## Command-Line Interface

The Component Tracker provides a **command-line interface** with the following commands:

### Core Commands

| Command | Description | Example |
|---------|-------------|---------|
| `list` | List all components in a target with package counts | `python scripts/package_tracker.py list --target rocky/10/x86_64` |
| `search` | Find components containing a specific package | `python scripts/package_tracker.py search nvidia-driver` |
| `add` | Add packages to a component | `python scripts/package_tracker.py add --target rocky/10/x86_64 nvidia cuda-toolkit` |
| `remove` | Remove packages from a component | `python scripts/package_tracker.py remove --target rocky/10/x86_64 nvidia nvtop` |
| `verify` | Check package availability in repositories | `python scripts/package_tracker.py verify --target rocky/10/x86_64` |

### Advanced Options

| Option | Description | Example |
|--------|-------------|---------|
| `--verify` | Verify packages exist in target repositories before adding | `add --verify` |
| `--force` | Override duplicate package warnings | `add --force` |
| `--all-targets` | Apply changes to all targets containing the component | `add --all-targets base htop` |
| `--after` | Insert component after a specific one in playbook | `playbook add --after base` |

Sources: [scripts/package_tracker.py](scripts/package_tracker.py#L850-L920)

## Repository Verification System

The **RepoVerifier** class ensures packages exist in the target's repositories before addition. It:

1. Constructs a **repository profile** for each target (e.g., `rocky/10`, `fedora/44`)
2. Uses `dnf repoquery` to check package availability
3. Caches results to avoid redundant queries
4. Handles **comps groups** (e.g., `@system-tools`) by skipping verification

### Supported Repository Profiles

| Target | Base Repositories | Additional Repositories |
|--------|-------------------|-------------------------|
| `rocky/10` | BaseOS, AppStream | EPEL 10, CRB, Plus, RT |
| `rocky/9` | BaseOS, AppStream | - |
| `fedora/44` | Fedora, Fedora Updates | COPR Syncopated |
| `almalinux/10` | BaseOS, AppStream, CRB | COPR Syncopated |

Sources: [scripts/package_tracker.py](scripts/package_tracker.py#L250-L280)

## Playbook Integration

The Component Tracker integrates with **Ansible playbooks** and **intent files** to manage component selection:

### Playbook Commands

| Command | Description | Example |
|---------|-------------|---------|
| `playbook list` | List components in a playbook with selection status | `playbook playbooks/build.yml list` |
| `playbook add` | Add components to a playbook | `playbook playbooks/build.yml add nvidia --after base` |
| `playbook remove` | Remove components from a playbook | `playbook playbooks/build.yml remove nvidia` |

### Playbook Component Selection

The `PlaybookSelection` class parses and modifies the `osbuild_blueprint_components` or `components` lists in:
- Playbooks (`playbooks/*.yml`)
- Intent files (`profiles/*.yml`, `profiles/examples/*.yml`)

Sources: [scripts/package_tracker.py](scripts/package_tracker.py#L400-L650)

## Textual User Interface (TUI)

For interactive management, the Component Tracker provides a **TUI** with:

1. **Target Selection**: Choose from available targets
2. **Component Browser**: View and select components with labels and package counts
3. **Package Editor**: Add/remove packages with conflict detection
4. **Playbook Editor**: Manage component selection in playbooks
5. **Verification**: Check package availability against repositories

```mermaid
flowchart TD
    A[Start TUI] --> B{Select Mode}
    B -->|Packages in a component| C[Select Target]
    B -->|Components in a playbook| D[Select Playbook]
    C --> E[Select Component]
    E --> F[Edit Packages / Add Packages / Show Details]
    D --> G[Check/Uncheck Components]
```

Sources: [scripts/package_tracker.py](scripts/package_tracker.py#L700-L850)

## Key Features

### Package Management

- **Idempotent Operations**: Adding existing packages or removing absent ones produces no changes
- **Conflict Detection**: Warns when adding packages that exist in other components
- **Quote Style Preservation**: Maintains existing YAML quote styles when adding packages
- **Comps Group Support**: Handles `@`-prefixed group names (e.g., `@system-tools`)

### Safety Mechanisms

- **Non-Empty Constraint**: Prevents removing the last package from a component
- **File Corruption Protection**: Validates YAML structure before writing changes
- **Atomic Writes**: Ensures files are either fully updated or unchanged
- **Input Validation**: Rejects invalid package names (spaces, special characters)

Sources: [scripts/package_tracker.py](scripts/package_tracker.py#L200-L400)

### Cross-Target Operations

- **Target Discovery**: Automatically detects all available targets in the repository
- **Prefix Matching**: Accepts partial target names (e.g., `rocky/10` for `rocky/10/x86_64`)
- **All-Targets Mode**: Apply changes to all targets containing a specific component

## Usage Examples

### Adding Packages to a Component

```bash
# Add a single package to the base component for Rocky 10
python scripts/package_tracker.py add --target rocky/10/x86_64 base htop

# Add multiple packages with verification
python scripts/package_tracker.py add --target rocky/10/x86_64 nvidia cuda-toolkit nvtop --verify

# Add a package to the same component across all targets
python scripts/package_tracker.py add --all-targets base ripgrep
```

### Searching for Packages

```bash
# Find which component contains a package
python scripts/package_tracker.py search nvidia-driver

# Search within a specific target
python scripts/package_tracker.py search --target rocky/10/x86_64 zsh
```

### Managing Playbook Components

```bash
# List components in a playbook
python scripts/package_tracker.py playbook playbooks/build.yml list

# Add a component to a playbook
python scripts/package_tracker.py playbook playbooks/build.yml add nvidia --after base

# Remove a component from a playbook
python scripts/package_tracker.py playbook playbooks/build.yml remove nvidia
```

### Verification

```bash
# Verify all packages in a component
python scripts/package_tracker.py verify --target rocky/10/x86_64 base

# Verify all packages in a target
python scripts/package_tracker.py verify --target rocky/10/x86_64
```

Sources: [scripts/package_tracker.py](scripts/package_tracker.py#L850-L977)

## Integration with Justfile

The Component Tracker integrates with the project's `Justfile` for streamlined workflows:

| Justfile Recipe | Description | Underlying Command |
|-----------------|-------------|---------------------|
| `just test-py` | Run pytest suite including package tracker tests | `pytest tests/test_package_tracker.py` |
| `just lint` | Validate component files and intents | Includes schema validation |

Sources: [Justfile](Justfile#L150-L200)

## Testing Strategy

The Component Tracker includes a **comprehensive test suite** (`tests/test_package_tracker.py`) with:

- **Unit Tests**: For core functionality (discovery, parsing, editing)
- **Integration Tests**: For CLI commands and TUI interactions
- **Mocking**: For external dependencies (dnf, questionary)
- **Fixture-Based**: Uses temporary directories with known component structures

### Test Coverage

| Test Category | Count | Description |
|---------------|-------|-------------|
| Discovery & Targets | 5 | Target discovery, resolution, and error handling |
| List & Search | 4 | Component listing and package searching |
| Add Operations | 15 | Package addition with various options and edge cases |
| Remove Operations | 5 | Package removal with safety checks |
| Verify Operations | 10 | Repository verification and error handling |
| TUI Tests | 10 | Interactive menu testing |
| Playbook Tests | 8 | Playbook component management |

Sources: [tests/test_package_tracker.py](tests/test_package_tracker.py#L1-L629)

## Best Practices

1. **Component Organization**:
   - Group related packages into logical components (e.g., `nvidia.yml` for NVIDIA drivers)
   - Use descriptive labels for easy identification
   - Include repository URLs for non-standard packages

2. **Package Naming**:
   - Use exact package names from repositories
   - Prefix comps groups with `@` (e.g., `@system-tools`)
   - Avoid special characters and spaces in package names

3. **Verification**:
   - Always use `--verify` when adding new packages
   - Regularly run verification on entire targets
   - Update repository URLs when distribution versions change

4. **Cross-Target Consistency**:
   - Use `--all-targets` for packages needed across multiple distributions
   - Verify component existence before adding packages
   - Check for conflicts when adding packages to multiple components

## Next Steps

For a deeper understanding of the OSBuild ecosystem, consider exploring:

- **[Component-Based Blueprint Composition](9-component-based-blueprint-composition)**: Learn how components are assembled into blueprints
- **[Intent Schema and Validation Rules](8-intent-schema-and-validation-rules)**: Understand the schema that validates build intents
- **[Essential Justfile Recipes](3-essential-justfile-recipes)**: Discover more build and test commands
- **[Package Tracker Internals](21-package-tracker-internals)**: Dive deeper into the implementation details