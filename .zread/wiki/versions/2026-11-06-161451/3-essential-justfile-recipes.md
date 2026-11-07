This page provides a structured reference for the **Justfile** recipes that form the single command interface for OSBuild Image Builder operations. It is designed for beginner developers to understand, execute, and combine recipes for builds, tests, package tracking, and controller setup. For foundational context, see [Overview of OSBuild Image Builder](1-overview-of-osbuild-image-builder). For hands-on execution guidance, see [Quick Start Guide for Building ISOs](2-quick-start-guide-for-building-isos).

---

## Architecture Overview
The **Justfile** organizes recipes into **four functional groups**, each mapping to a phase of the OSBuild workflow. The following diagram illustrates the relationship between groups, recipes, and their primary outputs.

```mermaid
flowchart TB
    subgraph Setup["🔧 Setup (Controller)"]
        A[setup] --> B[.venv + dependencies]
        C[doctor] --> D[tool diagnostics]
        E[check-host] --> F[builder validation]
    end

    subgraph Build["🏗️ Build (Images)"]
        G[iso] --> H[Installer ISO]
        I[bootc] --> J[Container Image]
        K[qcow2] --> L[VM Disk Image]
        M[cuda-container] --> N[CUDA Container]
        O[vagrant] --> P[Vagrant Box]
        Q[vagrant-add] --> R[Vagrant Registration]
        S[fetch] --> T[./dist/ artifacts]
        U[watch] --> V[Live Progress TUI]
    end

    subgraph Test["🧪 Test (Validation)"]
        W[lint] --> X[Code Quality]
        Y[validate-intents] --> Z[Schema Compliance]
        AA[test-py] --> AB[Python Tests]
        AC[test-bats] --> AD[BATS Tests]
        AE[test-ruby] --> AF[RSpec Tests]
        AG[test-features] --> AH[Cucumber Tests]
        AI[test] --> AJ[All Test Suites]
        AK[ci-lint] --> AL[CI Lint Stage]
        AM[ci-test] --> AN[CI Test Stage]
        AO[test-manifest] --> AP[Manifest Tests]
        AQ[test-vm] --> AR[VM Installation Tests]
        AS[mutant] --> AT[Mutation Testing]
    end

    subgraph Pkg["📦 Package Tracking"]
        BA[pkg] --> BB[Package Tracker CLI]
        BC[pkg-tui] --> BD[Interactive TUI]
        BE[pkg-search] --> BF[Package Search]
        BG[pkg-verify] --> BH[Component Verification]
        BI[pkg-verify-all] --> BJ[Full Target Audit]
    end

    Setup --> Build
    Build --> Test
    Build --> Pkg
    Test --> Pkg
```

**Key**:
- **Setup** recipes prepare the controller environment.
- **Build** recipes generate images (ISO, container, VM) on a remote builder.
- **Test** recipes validate code, intents, and builds.
- **Package Tracking** recipes manage and audit component packages.

Sources: [Justfile](Justfile#L1-L315)

---

## Setup Recipes
Setup recipes ensure the controller environment is properly configured before executing builds or tests. These recipes are **idempotent** and should be run once per development machine.

### Controller Dependencies
| Recipe | Description | Output |
|--------|-------------|--------|
| `just setup` | Installs `.venv`, pip packages, Ansible collections, and Ruby bundle. Requires no `sudo`. | `.venv/`, `Gemfile.lock` |
| `just doctor` | Reports the status of external tools (`bats`, `shellcheck`, `ansible-lint`, `rsync`, `ssh`, `vagrant`, `ksvalidator`). | Terminal output (found/missing) |
| `just check-host` | Validates SSH access, passwordless sudo, and `image-builder` availability on the builder (`tinybot` by default). | Terminal output (ok/failed) |

**Default Builder**:
The default builder is `tinybot`. To use an alternative builder (e.g., `gir`), override the `OSBUILD_HOST` environment variable:
```bash
OSBUILD_HOST=gir just check-host
# or
just host=gir check-host
```

**Environment Variables**:
- `OSBUILD_HOST`: Builder hostname (default: `tinybot`).
- `PATH`: Prepended with `.venv/bin` for Python tools.

Sources: [Justfile](Justfile#L10-L20), [Justfile](Justfile#L280-L315)

---

## Build Recipes
Build recipes generate OS images on the remote builder. All build recipes:
1. Run on the builder host (`tinybot` by default).
2. Use `ansible-playbook` under the hood.
3. Forward trailing arguments to `ansible-playbook`.
4. Support dry runs with `--check`.

### Image Types
| Recipe | Description | Playbook | Artifact | Builder Command |
|--------|-------------|----------|----------|-----------------|
| `just iso <intent>` | Builds an **installer ISO** from an intent file (path, `profiles/<name>.yml`, or `profiles/examples/<name>.yml`). | `playbooks/build.yml` | `<name>-<commit>.iso` | `ansible-playbook playbooks/build.yml --limit <host> -e @<intent> -e osbuild_only_generate=false` |
| `just bootc *args` | Builds a **host-native bootc container image**. | `playbooks/osbuild.yml` | `<name>-<commit>.tar` | `ansible-playbook playbooks/osbuild.yml --limit <host>` |
| `just qcow2 *args` | Builds a **VM disk image (qcow2)**. | `playbooks/osbuild.yml` | `<name>-<commit>.qcow2` | `ansible-playbook playbooks/osbuild.yml --limit <host> -e osbuild_build_bootc=false -e osbuild_image_type=qcow2 -e osbuild_only_generate=false` |
| `just cuda-container *args` | Builds a **Rocky Linux 10.2 CUDA container** and loads it into the builder's podman store. | `playbooks/osbuild-rocky-cuda-container.yml` | `rocky-10-2-cuda-container-<commit>.tar` | `ansible-playbook playbooks/osbuild-rocky-cuda-container.yml --limit <host> -e osbuild_only_generate=false` |
| `just vagrant *args` | Builds a **Fedora 44 minimal headless Vagrant box** (libvirt). | `playbooks/osbuild-fedora44-vagrant.yml` | `fedora-44-vagrant-minimal-<commit>.box` | `ansible-playbook playbooks/osbuild-fedora44-vagrant.yml --limit <host> -e osbuild_only_generate=false` |
| `just vagrant-add` | Fetches the newest Vagrant box and registers it as `syncopated/fedora44-minimal`. | N/A | `./dist/fedora-44-vagrant-minimal-*.box` | `vagrant box add --force --name syncopated/fedora44-minimal <box>` |

**Intent Resolution**:
The `iso` recipe accepts an **intent** as an argument. The intent can be:
1. A path to a YAML file (e.g., `profiles/studio.yml`).
2. A filename in `profiles/` (e.g., `studio`).
3. A filename in `profiles/examples/` (e.g., `rocky-10-2-workstation-openscap-cis-l2-workstation`).

The `_resolve_sh` helper resolves the intent path automatically. To list all available intents:
```bash
just intents
```

**Artifact Retrieval**:
Build artifacts are stored in `/var/tmp/osbuild-images/` on the builder. To copy them to the local `./dist/` directory:
```bash
just fetch <name>  # <name> is the intent name or artifact prefix
```

**Live Progress Monitoring**:
While a build runs, open a second terminal and execute:
```bash
just watch [--exit-on-done]
```
This launches the **TUI progress viewer**, which displays:
- Current phase, pipeline, and stage.
- Progress bar and elapsed time.
- Last log lines.
- Green `FINISHED` or red `FAILED` banner on completion.

Sources: [Justfile](Justfile#L76-L134), [Justfile](Justfile#L118-L123)

---

## Test Recipes
Test recipes validate the correctness of intents, code, and builds. They are organized into **individual suites** and **aggregated stages** for CI/CD.

### Individual Test Suites
| Recipe | Description | Tools | Scope |
|--------|-------------|-------|-------|
| `just lint` | Runs **code quality checks**: `ansible-lint`, `rubocop`, `shellcheck`, and `validate-intents`. | `ansible-lint`, `rubocop`, `shellcheck` | All code |
| `just validate-intents` | Validates all `profiles/examples/*.yml` against `schema/intent.schema.json`. | `jsonschema`, `yaml` | Example intents |
| `just test-py` | Runs the **Python test suite** (`pytest`). | `pytest` | `tests/` |
| `just test-bats` | Runs the **BATS test suite** for the `osbuild` role. | `bats` | `roles/osbuild/tests/` |
| `just test-ruby` | Runs the **RSpec test suite**. | `rspec` | `spec/` |
| `just test-features` | Runs the **Cucumber feature tests**. | `cucumber` | `features/` |
| `just test-role` | Runs **role validation playbooks** (e.g., `roles/osbuild/tests/validate_*.yml`). | `ansible-playbook` | Role tests |
| `just test-manifest` | Runs **manifest tests** against the installed `image-builder`. | `pytest` | `tests/test_manifest.py` |
| `just test-vm <iso>` | Installs an ISO into a VM for **end-to-end testing**. | `pytest` | `tests/test_vm_install.py` |
| `just mutant` | Runs **mutation testing** to evaluate test suite quality. | `mutant` | All code |

### Aggregated Test Stages
| Recipe | Description | Included Recipes |
|--------|-------------|------------------|
| `just test` | Runs **all test suites** (excluding `test-manifest`, `test-vm`, and `mutant`). | `test-py`, `test-bats`, `test-role`, `test-ruby`, `test-features` |
| `just ci-lint` | Runs the **CI lint stage**: `lint`, Justfile format check, and recipe list validation. | `lint`, `_check-list`, `--fmt --check --unstable` |
| `just ci-test` | Runs the **CI test stage**: all test suites. | `test` |

**Notes**:
- `just lint` uses **system-wide** tools (e.g., `ansible-lint`), not those in `.venv`. Ensure system tools are compatible with the repository's requirements.
- `just validate-intents` only checks **committed example intents** (`profiles/examples/`). Custom intents in `profiles/` are validated by the build playbook.
- `just test-manifest` and `just test-vm` are **not included in `ci-test`** due to their dependency on the installed `image-builder` or VM environment.

Sources: [Justfile](Justfile#L136-L200), [Justfile](Justfile#L201-L240)

---

## Package Tracking Recipes
Package tracking recipes manage and audit **components** and their packages across **targets** (distro/arch combinations). A **target** is a directory like `rocky/10/x86_64` containing component files.

| Recipe | Description | Example |
|--------|-------------|---------|
| `just pkg *args` | Runs the **package tracker CLI** (`scripts/package_tracker.py`) with any arguments. | `just pkg list --target rocky/10/x86_64` |
| `just pkg-tui` | Launches the **interactive TUI** for package tracking. | `just pkg-tui` |
| `just pkg-search <name>` | Searches for packages across all targets/components. | `just pkg-search nvidia` |
| `just pkg-verify <target> [component]` | Audits a component (or entire target) against its repositories. | `just pkg-verify rocky/10 base` |
| `just pkg-verify-all` | Audits **all targets** (exits 1 if any fail). | `just pkg-verify-all` |

**Targets**:
The following targets are supported (with `x86_64` architecture implied if omitted):
- `almalinux/10`
- `almalinux/9`
- `fedora/43`
- `fedora/44`
- `rocky/10`
- `rocky/9`

**Component Operations**:
| Operation | Command | Description |
|-----------|---------|-------------|
| List components | `just pkg list --target <target>` | Lists all components in a target. |
| Add packages | `just pkg add --target <target> <component> <packages> --verify` | Adds packages to a component and verifies against repos. |
| Remove packages | `just pkg remove --target <target> <component> <packages>` | Removes packages from a component. |

Sources: [Justfile](Justfile#L242-L270)

---
## Recipe Groups and Organization
The Justfile uses **groups** to categorize recipes for filtering and documentation. The following table summarizes the groups and their recipes:

| Group | Recipes | Purpose |
|-------|---------|---------|
| `build` | `iso`, `bootc`, `qcow2`, `cuda-container`, `vagrant`, `vagrant-add`, `intents`, `fetch`, `check-host`, `watch` | Image building and retrieval. |
| `test` | `lint`, `validate-intents`, `test-py`, `test-bats`, `test-ruby`, `test-features`, `test`, `ci-lint`, `ci-test`, `test-manifest`, `test-vm`, `mutant` | Validation and testing. |
| `pkg` | `pkg`, `pkg-tui`, `pkg-search`, `pkg-verify`, `pkg-verify-all` | Package tracking and auditing. |
| `setup` | `setup`, `doctor` | Controller setup and diagnostics. |

**Private Recipes**:
The Justfile includes **private recipes** (prefixed with `_`) for internal use:
- `_intent_sh`: Shell helpers for intent resolution.
- `_resolve_sh`: Resolves intent paths.
- `_name_sh`: Extracts artifact names from intents.
- `_shellcheck`: Runs `shellcheck` on shell scripts.
- `_check-list`: Validates the presence of all expected recipes.

Sources: [Justfile](Justfile#L25-L75), [Justfile](Justfile#L130-L134)

---
## Practical Workflows
### Workflow 1: Building a Custom ISO
1. **List available intents**:
   ```bash
   just intents
   ```
2. **Copy an example intent** (e.g., `rocky-10-2-workstation-openscap-cis-l2-workstation.yml`):
   ```bash
   cp profiles/examples/rocky-10-2-workstation-openscap-cis-l2-workstation.yml profiles/studio.yml
   ```
3. **Edit the intent** (`profiles/studio.yml`):
   - Set `intent.name` (e.g., `studio`).
   - Set `intent.hostname` (e.g., `my-workstation`).
   - Configure `intent.users`, `intent.disk.size_gib`, and `intent.locale`.
4. **Validate the intent**:
   ```bash
   just validate-intents
   ```
5. **Build the ISO**:
   ```bash
   just iso studio
   ```
6. **Monitor progress** (in a second terminal):
   ```bash
   just watch
   ```
7. **Fetch the ISO**:
   ```bash
   just fetch studio
   ```

### Workflow 2: Running All Tests
1. **Set up the controller**:
   ```bash
   just setup
   ```
2. **Run linting**:
   ```bash
   just lint
   ```
3. **Run all test suites**:
   ```bash
   just test
   ```
4. **Run CI stages**:
   ```bash
   just ci-lint
   just ci-test
   ```

### Workflow 3: Auditing Packages
1. **List components for a target**:
   ```bash
   just pkg list --target rocky/10/x86_64
   ```
2. **Search for a package**:
   ```bash
   just pkg-search nvidia
   ```
3. **Verify a component**:
   ```bash
   just pkg-verify rocky/10 base
   ```
4. **Audit all targets**:
   ```bash
   just pkg-verify-all
   ```

Sources: [docs/just-for-dummies.md](docs/just-for-dummies.md#L1-L185)

---
## Next Steps
- **For hands-on ISO building**: Proceed to [Quick Start Guide for Building ISOs](2-quick-start-guide-for-building-isos).
- **For intent validation**: See [Validating Intents Against Schema](5-validating-intents-against-schema).
- **For testing strategies**: Explore [Running Test Suites](6-running-test-suites).
- **For package management**: Dive into [Package Management with Component Tracker](4-package-management-with-component-tracker).