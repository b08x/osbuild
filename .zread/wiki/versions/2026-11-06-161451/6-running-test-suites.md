This guide explains how to execute and interpret the test suites in the OSBuild Image Builder project. It covers all test types (unit, integration, validation, and end-to-end), their purposes, and how to run them using the `just` command interface.

---

## Test Suite Overview
The project employs a **multi-layered testing strategy** to ensure reliability across the build pipeline, progress tracking, and image generation. Tests are organized into four primary categories:

| **Category**       | **Framework**       | **Purpose**                                                                 | **Execution Time** | **Scope**                          |
|--------------------|---------------------|-----------------------------------------------------------------------------|--------------------|------------------------------------|
| Unit (Ruby)        | RSpec               | Validate parser, module, CLI, and viewer logic                            | Fast               | Local development                  |
| Unit (Python)      | pytest              | Test intent schema, component logic, and manifest generation              | Fast               | Local development                  |
| Integration        | Cucumber            | Drive ansible-playbook with stubs to test progress parsing and module     | Medium             | Local development                  |
| Validation         | BATS                | Test Ansible role behavior (kickstart, hardening, repo preflight)         | Medium             | Local development                  |
| End-to-End         | pytest + Ansible    | Full VM installation and build validation                                 | Slow               | Requires builder hosts (gir/tinybot)|

**Architectural Relationship**:
```mermaid
graph TD
    A[Unit Tests] --> B[Integration Tests]
    B --> C[Validation Tests]
    C --> D[End-to-End Tests]
    A -->|Ruby| E[RSpec]
    A -->|Python| F[pytest]
    B --> G[Cucumber]
    C --> H[BATS]
    D --> I[Ansible + pytest]
    E --> J[Parser/Module/CLI]
    F --> K[Intent/Manifest/Package Tracker]
    G --> L[Progress Parsing/Module Contract]
    H --> M[Role Behavior]
    I --> N[VM Installation/Build Validation]
```

Sources: [Justfile](Justfile#L200-L230), [Gemfile](Gemfile#L1-L43), [requirements.txt](requirements.txt#L1-L13)

---

## Prerequisites
Before running tests, ensure the development environment is set up:

1. **Ruby Environment**:
   - Install Ruby version specified in `.ruby-version` (e.g., `3.2.2`).
   - Run `bundle install` to install gems (RSpec, Cucumber, etc.).
   - Sources: [Gemfile](Gemfile#L1-L43), [Justfile](Justfile#L280-L290)

2. **Python Environment**:
   - Create a virtual environment: `python3 -m venv .venv`.
   - Install dependencies: `.venv/bin/pip install -r requirements.txt`.
   - Sources: [requirements.txt](requirements.txt#L1-L13), [Justfile](Justfile#L280-L290)

3. **System Tools**:
   - Install `ansible-lint`, `shellcheck`, `bats`, and `ksvalidator`.
   - Verify with `just doctor`.
   - Sources: [Justfile](Justfile#L300-L310)

4. **Builder Hosts (Optional)**:
   - For end-to-end tests, ensure SSH access to `gir` and `tinybot` with passwordless sudo.
   - Validate with `just check-host`.
   - Sources: [Justfile](Justfile#L110-L125)

---

## Running Test Suites

### 1. Linting and Static Analysis
Linting validates code style and schema compliance before running tests.

**Command**:
```bash
just lint
```
**Scope**:
- **ansible-lint**: Checks Ansible playbooks and roles for best practices.
- **rubocop**: Enforces Ruby style guidelines.
- **shellcheck**: Validates shell scripts for syntax errors.
- **validate-intents**: Validates all `profiles/examples/*.yml` against `schema/intent.schema.json`.

**Example Output**:
```
ansible-lint roles/osbuild/tasks/build.yml
rubocop gems/osbuild_progress lib/osbuild_progress_viewer
validate-intents: profiles/examples/fedora-44-workstation.yml ok
```

Sources: [Justfile](Justfile#L145-L160)

---

### 2. Unit Tests (Ruby)
Unit tests for Ruby components (parser, module, CLI, viewer) use **RSpec**.

**Command**:
```bash
just test-ruby
```
**Scope**:
- **Parser**: Validates JSON Lines (`*.jsonl`) parsing logic.
  Sources: [spec/osbuild_progress/parser_spec.rb](spec/osbuild_progress/parser_spec.rb#L1-L50)
- **Module**: Tests the `osbuild_image_build` Ansible module.
  Sources: [spec/osbuild_image_build_module_spec.rb](spec/osbuild_image_build_module_spec.rb#L1-L40)
- **CLI**: Validates command-line argument handling for `osbuild-progress`.
  Sources: [spec/osbuild_progress/cli_spec.rb](spec/osbuild_progress/cli_spec.rb#L1-L50)
- **Viewer Model**: Tests the TUI model for progress tracking.
  Sources: [spec/osbuild_progress_viewer/model_spec.rb](spec/osbuild_progress_viewer/model_spec.rb#L1-L50)

**Key Features**:
- Uses fixtures from `spec/fixtures/image_builder/` (e.g., `success.log`, `failure.log`).
- Tests edge cases like malformed JSON, truncated lines, and template injection.
- Sources: [spec/spec_helper.rb](spec/spec_helper.rb#L1-L29), [features/quality_gates.feature](features/quality_gates.feature#L10-L20)

---

### 3. Unit Tests (Python)
Unit tests for Python components (intent validation, manifest generation, package tracking) use **pytest**.

**Command**:
```bash
just test-py
```
**Scope**:
| **Test File**                     | **Purpose**                                                                 |
|-----------------------------------|-----------------------------------------------------------------------------|
| `test_intent.py`                  | Validates intent schema and blueprint generation logic.                  |
| `test_manifest.py`                | Tests manifest generation for image-builder.                              |
| `test_package_tracker.py`         | Validates package dependency resolution and tracking.                     |
| `test_component_fragments.py`     | Tests component-based blueprint composition.                              |
| `test_disk_sizing.py`             | Validates disk layout and volume sizing calculations.                     |
| `test_openscap_tailoring.py`      | Tests OpenSCAP hardening profile customization.                            |
| `test_repo_hygiene.py`            | Validates repository metadata and component isolation.                     |

**Example**:
```python
# Run a specific test file
just test-py tests/test_intent.py

# Run with verbose output
just test-py -v
```

Sources: [tests/conftest.py](tests/conftest.py#L1-L18), [Justfile](Justfile#L170-L175)

---

### 4. Integration Tests (Cucumber)
Integration tests drive **ansible-playbook** with stubs to validate progress parsing, module behavior, and viewer interactions.

**Command**:
```bash
just test-features
```
**Scope**:
| **Feature File**               | **Purpose**                                                                 |
|--------------------------------|-----------------------------------------------------------------------------|
| `progress_parser.feature`      | Tests parsing of progress JSON Lines files.                                |
| `progress_file.feature`        | Validates progress file generation and linking.                           |
| `module_contract.feature`      | Tests the `osbuild_image_build` module contract.                           |
| `parser_cli.feature`           | Validates CLI argument handling for the progress parser.                   |
| `viewer.feature`               | Tests the TUI viewer (`bin/osbuild-progress`).                             |
| `playbook_build.feature`       | Drives `build.yml` with stubs to test build progress.                      |
| `quality_gates.feature`        | Validates RSpec/Cucumber coverage and linting.                             |
| `misuse_boundaries.feature`    | Tests STRIDE misuse cases (tampering, DoS, elevation of privilege).       |
| `readme_schema.feature`        | Validates README schema compliance.                                        |

**Key Scenarios**:
- **Progress Parsing**: Validates handling of `stage`, `result`, and `error` events.
  Sources: [features/progress_parser.feature](features/progress_parser.feature#L1-L50)
- **Module Contract**: Tests required parameters (`blueprint`, `distro`, `image_type`).
  Sources: [features/module_contract.feature](features/module_contract.feature#L1-L50)
- **Misuse Boundaries**: Ensures template syntax in progress records is **not** evaluated.
  Sources: [features/misuse_boundaries.feature](features/misuse_boundaries.feature#L1-L50)

**Stub Infrastructure**:
- Uses `features/support/stubs/image_builder_stub` to simulate `image-builder`.
- Progress files are captured in `spec/fixtures/image_builder/`.
- Sources: [features/support/env.rb](features/support/env.rb#L1-L50)

---
### 5. Validation Tests (BATS)
Validation tests verify **Ansible role behavior** using **BATS** (Bash Automated Testing System).

**Command**:
```bash
just test-bats
```
**Scope**:
| **Test File**                     | **Purpose**                                                                 |
|-----------------------------------|-----------------------------------------------------------------------------|
| `roles/osbuild/tests/kickstart/`  | Validates kickstart injection and syntax.                                  |
| `roles/osbuild/tests/hardening/`  | Tests OpenSCAP hardening profiles (CIS, PCI-DSS).                          |
| `roles/osbuild/tests/preflight/`  | Validates repository preflight checks.                                     |
| `roles/osbuild/tests/firstboot/`  | Tests firstboot splash and Ansible-pull integration.                       |

**Inventory**:
- Uses `roles/osbuild/tests/inventory` (localhost, host1-4).
- Sources: [roles/osbuild/tests/inventory](roles/osbuild/tests/inventory#L1-L9)

**Example**:
```bash
# Run a specific BATS test
bats roles/osbuild/tests/kickstart/kickstart.bats
```

Sources: [Justfile](Justfile#L180-L185)

---
### 6. Role Validation Playbooks
Validation playbooks test **Ansible role logic** without full builds.

**Command**:
```bash
just test-role
```
**Scope**:
| **Playbook**                          | **Purpose**                                                                 |
|---------------------------------------|-----------------------------------------------------------------------------|
| `validate_build_modes.yml`            | Tests ISO, bootc, and qcow2 build modes.                                   |
| `validate_firstboot_injection.yml`    | Validates firstboot splash and Ansible-pull integration.                   |
| `validate_hardening.yml`              | Tests OpenSCAP hardening profile application.                              |
| `validate_kickstart_injection.yml`    | Validates kickstart template injection.                                    |
| `validate_repo_preflight.yml`         | Tests repository preflight checks.                                         |
| `validate_schema.py`                  | Validates intent schema compliance.                                        |

Sources: [Justfile](Justfile#L185-L195), [roles/osbuild/tests/validate_*.yml](roles/osbuild/tests/validate_build_modes.yml#L1-L20)

---
### 7. End-to-End Tests
End-to-end tests validate **full builds** and **VM installations**. These require builder hosts (`gir`, `tinybot`) and are **not** part of `ci-test`.

#### a. Manifest Tests
Validates manifest generation against the installed `image-builder`.

**Command**:
```bash
just test-manifest
```
**Scope**:
- Tests manifest generation for all supported distros (Fedora, Rocky, AlmaLinux).
- Requires `image-builder` to be installed on the controller.
- Sources: [tests/test_manifest.py](tests/test_manifest.py#L1-L50)

#### b. VM Installation Tests
Installs a generated ISO into a VM and validates the result.

**Command**:
```bash
just test-vm <iso_path>
```
**Scope**:
- Boots the ISO in a VM (using `libvirt` or `qemu`).
- Validates firstboot execution and Ansible-pull integration.
- Sources: [tests/test_vm_install.py](tests/test_vm_install.py#L1-L50)

---
### 8. Mutation Testing (Optional)
Mutation testing validates the **quality of test coverage** by introducing faults and checking if tests catch them.

**Command**:
```bash
just mutant
```
**Scope**:
- Uses `mutant` to introduce mutations in Ruby code.
- Runs RSpec to detect if mutations are caught.
- **Warning**: Slow (can take hours for large codebases).
- Sources: [Justfile](Justfile#L230-L235), [.mutant.yml](.mutant.yml#L1-L20)

---

## Test Execution Workflows

### Local Development
For rapid feedback during development:
```bash
# Run all fast tests (unit + integration)
just test-py test-ruby test-features

# Run linting + all tests
just lint test
```

### CI Pipeline
The CI pipeline runs the following stages:
1. **Lint**: `just ci-lint` (linting + Justfile format check).
2. **Test**: `just ci-test` (all tests except end-to-end).
   - Excludes `test-manifest`, `test-vm`, and `mutant`.

**Command**:
```bash
just ci-lint ci-test
```
Sources: [Justfile](Justfile#L210-L225)

---
### Full Validation (Pre-Release)
For comprehensive validation before a release:
```bash
# 1. Lint and fast tests
just ci-lint ci-test

# 2. End-to-end tests (requires builder hosts)
just test-manifest
just test-vm dist/fedora-44-workstation.iso

# 3. Mutation testing (optional)
just mutant
```

---
## Test Suite Dependencies
```mermaid
graph LR
    A[just lint] --> B[ansible-lint]
    A --> C[rubocop]
    A --> D[shellcheck]
    A --> E[validate-intents]
    B --> F[Ansible Playbooks]
    C --> G[Ruby Code]
    D --> H[Shell Scripts]
    E --> I[Intent YAML Files]
    J[just test-py] --> K[pytest]
    K --> L[Python Components]
    M[just test-ruby] --> N[RSpec]
    N --> O[Ruby Components]
    P[just test-features] --> Q[Cucumber]
    Q --> R[Ansible Module + Stubs]
    S[just test-bats] --> T[BATS]
    T --> U[Ansible Role Behavior]
    V[just test-role] --> W[Validation Playbooks]
    W --> X[Ansible Role Logic]
```

---
## Troubleshooting

| **Issue**                          | **Solution**                                                                 |
|------------------------------------|-----------------------------------------------------------------------------|
| Missing Ruby version               | Install Ruby via `~/.config/yadm/bootstrap.d` or `rbenv`.                  |
| Missing Python dependencies        | Run `just setup` to create `.venv` and install dependencies.               |
| BATS tests fail on macOS           | Use `gnu-sed` and `gnu-getopt` (BATS requires GNU coreutils).              |
| Cucumber tests fail with SSH errors| Ensure `gir` and `tinybot` are reachable via SSH with passwordless sudo.   |
| `image-builder` not found          | Install `image-builder` RPM or run `just setup`.                            |
| Progress parser fails              | Check `spec/fixtures/image_builder/` for expected log formats.              |

Sources: [Justfile](Justfile#L280-L315), [features/qa-procedure.md](features/qa-procedure.md#L1-L61)

---
## Next Steps
- **For Build Validation**: Proceed to [Validating Intents Against Schema](5-validating-intents-against-schema) to ensure your intents are compliant before testing.
- **For Build Execution**: Refer to [Essential Justfile Recipes](3-essential-justfile-recipes) for build commands.
- **For Advanced Testing**: Explore [Testing Strategy (BATS, RSpec, Cucumber, pytest)](22-testing-strategy-bats-rspec-cucumber-pytest) for deeper insights into the test architecture.