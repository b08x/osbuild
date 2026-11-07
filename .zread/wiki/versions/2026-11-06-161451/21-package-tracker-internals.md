The **Package Tracker** is a Python-based subsystem that manages package lists across component files in the osbuild role's directory structure. It provides a unified interface for listing, searching, adding, removing, and verifying packages across multiple distribution targets, while preserving file formatting and enforcing architectural constraints.

---

## Architecture Overview

The Package Tracker follows a **layered architecture** with clear separation of concerns:

```mermaid
graph TD
    A[CLI/TUI Interface] --> B[Command Handlers]
    B --> C[ComponentStore]
    C --> D[Component Files]
    B --> E[RepoVerifier]
    E --> F[External Repositories]
    B --> G[PlaybookSelection]
    G --> H[Playbook Files]
```

**Core Layers**:
1. **Interface Layer**: CLI commands and TUI menus (`main()`, `tui_main_loop()`)
2. **Business Logic Layer**: Command handlers (`cli_add()`, `cli_remove()`, etc.)
3. **Data Access Layer**: `ComponentStore` for component file operations
4. **Verification Layer**: `RepoVerifier` for repository availability checks
5. **Playbook Integration Layer**: `PlaybookSelection` for managing component selections in playbooks

Sources: [scripts/package_tracker.py](scripts/package_tracker.py#L1-L977)

---

## Component File Structure

Component files are YAML documents organized in a **hierarchical directory structure**:

```
roles/osbuild/files/
├── <distro>/
│   └── <major>/
│       └── <arch>/
│           └── components/
│               ├── base.yml
│               ├── desktop.yml
│               └── ...
```

**Component File Schema**:
```yaml
label: "Human-readable description"
repo_urls: [list of additional repository URLs]
services: [list of services to enable]
kernel_args: [list of kernel arguments]
fragment: "optional TOML fragment path"
packages: [list of package names]
```

**Key Constraints**:
- Package names must match regex: `^@?[A-Za-z0-9][A-Za-z0-9._+:@-]*$`
- Package lists must be non-empty (removal of last package is refused)
- Names starting with `@` are treated as comps groups (skipped during verification)
- Quoting style is preserved from the last item in the list

Sources: [scripts/package_tracker.py](scripts/package_tracker.py#L99-L123), [roles/osbuild/files/rocky/10/x86_64/components/base.yml](roles/osbuild/files/rocky/10/x86_64/components/base.yml#L1-L86)

---

## Core Data Structures

### Component Dataclass
```python
@dataclass
class Component:
    name: str              # Component filename without extension
    path: Path             # Full filesystem path
    label: str             # Human-readable description
    packages: List[str]    # List of package names
    repo_urls: List[str]   # Additional repository URLs
    services: List[str]    # Services to enable
    kernel_args: List[str] # Kernel command-line arguments
    fragment: str          # Optional TOML fragment reference
```

### ComponentStore Class
Manages all component files for a single target directory (`<distro>/<major>/<arch>`):

**Responsibilities**:
- Loading and parsing component files (`load()`, `components()`)
- Adding packages with style preservation (`add()`)
- Removing packages with safety checks (`remove()`)
- Finding packages across components (`find()`, `conflicts()`)
- Validating package names (`validate_package_name()`)

**File Editing Principles**:
- Preserves all comments and whitespace
- Maintains original quoting style
- Only modifies the `packages:` block list
- Validates edits before writing (prevents corruption)

Sources: [scripts/package_tracker.py](scripts/package_tracker.py#L125-L260)

---

## Repository Verification System

### Base Repository Profiles
The system maintains **predefined repository profiles** for each supported distribution:

| Distribution | Version | Base Repositories |
|--------------|---------|-------------------|
| rocky        | 10      | rocky-baseos, rocky-appstream, copr-syncopated |
| rocky        | 9       | rocky-baseos, rocky-appstream |
| almalinux    | 10      | almalinux-baseos, almalinux-appstream, almalinux-crb, copr-syncopated |
| almalinux    | 9       | almalinux-baseos, almalinux-appstream, almalinux-crb |
| fedora       | 43      | fedora, fedora-updates, copr-syncopated |
| fedora       | 44      | fedora, fedora-updates, copr-syncopated |

**Repository Resolution**:
1. Base repos are selected by `<distro>/<major>` (e.g., `rocky/10`)
2. Component-specific `repo_urls` are appended
3. Metalink URLs are excluded (not supported by `--repofrompath`)
4. Duplicate URLs are deduplicated

Sources: [scripts/package_tracker.py](scripts/package_tracker.py#L262-L300)

### RepoVerifier Class
Validates package availability against target repositories using `dnf repoquery`:

**Verification Process**:
1. Constructs a `dnf repoquery` command with:
   - `--forcearch` for target architecture
   - `--repofrompath` for each repository URL
   - `--latest-limit=1` for efficiency
   - `--qf "%{name} %{repoid}\n"` for output formatting
2. Caches results per package name
3. Handles comps groups (`@name`) as special cases (skipped)
4. Reports repository ID for found packages, `None` for missing

**Error Handling**:
- Network failures raise `RuntimeError` (not mistaken for missing packages)
- Invalid package names (options, spaces) are rejected upfront
- Missing `dnf` binary is detected via `dnf_available()`

Sources: [scripts/package_tracker.py](scripts/package_tracker.py#L302-L395)

---
## Command Interface

### CLI Commands
| Command | Description | Key Options |
|---------|-------------|-------------|
| `list` | List components with package counts | `--target` (required) |
| `search` | Find components containing a package | `--target` (optional) |
| `add` | Add packages to a component | `--target`, `--verify`, `--force`, `--all-targets` |
| `remove` | Remove packages from a component | `--target` |
| `verify` | Check package availability | `--target`, `[component]` |
| `playbook` | Manage playbook component selections | `list\|add\|remove`, `--target`, `--after` |
| `tui` | Launch interactive menu | - |

**Exit Codes**:
- `0`: Success
- `1`: Partial success (some packages refused)
- `2`: Error (validation failure, missing dependencies, etc.)

Sources: [scripts/package_tracker.py](scripts/package_tracker.py#L830-L977)

### TUI Interface
The **Text-Based User Interface** provides:
1. **Target Selection**: Single-target mode skips prompt
2. **Component Browser**: List components with labels and package counts
3. **Component Actions**:
   - **Edit packages**: Checkbox interface for removal
   - **Add packages**: Text input with comma/space separation
   - **Show details**: Display all component metadata
4. **Playbook Editor**: Checkbox interface for component selection

**TUI Features**:
- Confirmation dialogs for destructive operations
- Conflict detection with override options
- Verification toggle (when `dnf` is available)
- Back/Exit navigation with sentinel values

Sources: [scripts/package_tracker.py](scripts/package_tracker.py#L600-L829)

---
## Playbook Integration

### PlaybookSelection Class
Manages the `osbuild_blueprint_components` or `components` list in playbooks and intent files:

**Capabilities**:
- Parse component block lists from playbooks
- Add components (with `--after` positioning)
- Remove components (refuses to empty the list)
- Extract target from playbook metadata (`osbuild_distro`, `arch`)

**File Editing Principles**:
- Preserves all non-component-list content byte-for-byte
- Maintains indentation and comments
- Validates edits before writing

**Target Resolution**:
1. Extract `osbuild_distro` and `arch` from playbook
2. Match against available targets
3. Allow override via `--target` option

Sources: [scripts/package_tracker.py](scripts/package_tracker.py#L400-L600)

---
## Conflict Detection and Resolution

### Duplicate Package Handling
The system detects when a package exists in multiple components:

**Detection**:
- `ComponentStore.conflicts()` identifies packages in other components
- Triggered during `add` operations

**Resolution Options**:
1. **Refuse** (default): Package is not added, warning is shown
2. **Force** (`--force`): Package is added despite duplicates
3. **Verify** (`--verify`): Check repository availability first

**Conflict Reporting**:
- Shows which components already contain the package
- Allows informed decision-making in TUI

Sources: [scripts/package_tracker.py](scripts/package_tracker.py#L165-L175), [scripts/package_tracker.py](scripts/package_tracker.py#L450-L480)

---
## File Editing Safety Mechanisms

### Validation Before Writing
1. **YAML Parsing**: Verify edited content is valid YAML
2. **Package Set Verification**: Ensure resulting package list matches expected set
3. **Non-Empty Check**: Prevent removal of last package
4. **Corruption Detection**: Compare expected vs. actual package lists

### Style Preservation
1. **Indentation**: Matches the last item in the list
2. **Quoting**: Preserves existing quote style (or adds quotes for special characters)
3. **Comments**: All comments and whitespace are preserved
4. **Order**: New packages are appended (existing order unchanged)

Sources: [scripts/package_tracker.py](scripts/package_tracker.py#L200-L260)

---
## Testing Strategy

The Package Tracker includes **comprehensive test coverage** with:

**Test Categories**:
1. **Discovery Tests**: Target and component detection
2. **CRUD Tests**: Add, remove, list, search operations
3. **Verification Tests**: Repository availability checks
4. **TUI Tests**: Interactive menu flows
5. **Playbook Tests**: Component selection management
6. **Edge Cases**: Invalid names, empty lists, conflicts

**Test Fixtures**:
- Temporary directory trees with sample component files
- Mocked `dnf` and `questionary` dependencies
- Parametrized tests for multiple scenarios

**Key Test Files**:
- `tests/test_package_tracker.py`: 629 lines of test cases

Sources: [tests/test_package_tracker.py](tests/test_package_tracker.py#L1-L629)

---
## Performance Considerations

### Caching
- **Repository Verification**: Results cached per package name in `RepoVerifier.cache`
- **Target Discovery**: Results computed once per session

### Batch Operations
- **Bulk Verification**: Single `dnf repoquery` call for multiple packages
- **All-Targets Add**: Parallel-like operation across all targets with a component

### Efficient Parsing
- **Lazy Loading**: Components loaded only when needed
- **Regex Matching**: Efficient pattern matching for YAML parsing

Sources: [scripts/package_tracker.py](scripts/package_tracker.py#L350-L395)

---
## Integration Points

### With OSBuild Role
- **File Location**: Component files in `roles/osbuild/files/<distro>/<major>/<arch>/components/`
- **Playbook Integration**: Manages `osbuild_blueprint_components` in playbooks
- **Intent Files**: Supports `components:` in intent YAML files

### With External Systems
- **DNF**: Repository queries via `dnf repoquery`
- **COPR**: Syncopated repository URLs for additional packages

Sources: [scripts/package_tracker.py](scripts/package_tracker.py#L1-L50), [roles/osbuild/files/rocky/10/x86_64/components/base.yml](roles/osbuild/files/rocky/10/x86_64/components/base.yml#L1-L86)

---
## Next Steps

For practical usage of the Package Tracker:
- [Package Management with Component Tracker](4-package-management-with-component-tracker)
- [Component-Based Blueprint Composition](9-component-based-blueprint-composition)
- [Repository Cascading and Component Isolation](19-repository-cascading-and-component-isolation)

For testing and validation:
- [Running Test Suites](6-running-test-suites)
- [Validating Intents Against Schema](5-validating-intents-against-schema)