This document outlines the multi-layered testing strategy for the **osbuild** project, integrating **BATS** (Bash Automated Testing System), **RSpec** (Ruby), **Cucumber** (Behavior-Driven Development), and **pytest** (Python) to validate the image-building pipeline, progress monitoring, and infrastructure provisioning. The strategy aligns with the **Diátaxis** framework, separating *tutorials*, *how-to guides*, *explanations*, and *reference material* while ensuring **AIDA** (Attention → Interest → Desire → Action) narrative flow for advanced developers.

---

## **1. Testing Architecture Overview**
The testing stack is organized into **four primary layers**, each addressing distinct concerns:

| **Layer**               | **Framework** | **Scope**                                                                 | **Execution Context**               | **Primary Audience**          |
|-------------------------|---------------|---------------------------------------------------------------------------|------------------------------------|--------------------------------|
| **Unit (Ruby)**         | RSpec         | Gem internals, parser logic, CLI contracts, viewer model                 | Local (controller)                 | Ruby developers               |
| **Integration (Ruby)**  | Cucumber      | End-to-end workflows, Ansible module interactions, progress file parsing | Local (controller + stubs)         | DevOps, QA engineers           |
| **Unit (Python)**       | pytest        | Intent validation, blueprint generation, package tracking, disk sizing  | Local (controller)                 | Python developers             |
| **Infrastructure**      | BATS          | Role validation, Ansible playbook syntax, shell scripts                 | Local/Remote (builder hosts)       | Infrastructure engineers      |

**Architectural Relationships**:
- **RSpec** validates the **osbuild_progress** gem and viewer components.
- **Cucumber** drives **Ansible playbooks** against a **stub image-builder** to test progress parsing and module behavior.
- **pytest** focuses on **intent-driven generation** and **blueprint validation**.
- **BATS** ensures **Ansible role hygiene** and **shell script correctness**.

```mermaid
graph TD
    A[RSpec] -->|Validates| B[osbuild_progress Gem]
    A -->|Validates| C[Viewer Model]
    D[Cucumber] -->|Drives| E[Ansible Playbooks]
    D -->|Uses| F[Stub Image-Builder]
    D -->|Validates| G[Progress File Parsing]
    H[pytest] -->|Validates| I[Intent Schema]
    H -->|Validates| J[Blueprint Generation]
    K[BATS] -->|Validates| L[Ansible Role Tasks]
    K -->|Validates| M[Shell Scripts]
    E -->|Depends On| B
    G -->|Depends On| B
```

Sources: [Gemfile](Gemfile#L1-L43), [Justfile](Justfile#L200-L220), [features/quality_gates.feature](features/quality_gates.feature#L1-L33)

---

## **2. RSpec: Ruby Unit Testing**
**Purpose**: Validate the **osbuild_progress** gem, CLI tools, and viewer model with **isolated unit tests**.

### **2.1. Test Suites**
| **Suite**                          | **File**                                      | **Focus**                                                                 |
|------------------------------------|-----------------------------------------------|---------------------------------------------------------------------------|
| Parser                             | `spec/osbuild_progress/parser_spec.rb`        | Progress file parsing, record emission, stage tracking                  |
| CLI                                | `spec/osbuild_progress/cli_spec.rb`           | Command-line interface contracts, argument handling                      |
| Runner/Watch                       | `spec/osbuild_progress/runner_spec.rb`        | Async progress monitoring, file watching                                 |
| Writer                             | `spec/osbuild_progress/writer_spec.rb`        | JSONL record serialization, file I/O                                     |
| Redactor                           | `spec/osbuild_progress/redactor_spec.rb`      | Sensitive data redaction (e.g., paths, credentials)                     |
| Poll Line                          | `spec/osbuild_progress/poll_line_spec.rb`     | Progress bar rendering, spinner logic                                    |
| Viewer Model                       | `spec/osbuild_progress_viewer/model_spec.rb`  | TUI state management, panel updates                                      |
| Viewer Sources                     | `spec/osbuild_progress_viewer/sources_spec.rb`| SSH-based progress file discovery                                        |
| Viewer Inventory                   | `spec/osbuild_progress_viewer/inventory_spec.rb`| Host inventory parsing, connection validation                           |
| Ansible Module                     | `spec/osbuild_image_build_module_spec.rb`     | Module argument validation, error handling                               |

### **2.2. Key Patterns**
- **Fixture-Driven Testing**: Uses **real-world logs** (`spec/fixtures/image_builder/success.log`, `failure.log`) to ensure parsing accuracy.
  - Example: Parser tests assert **1699 records** for `success.log` with **22 stages** across pipelines (`build`, `os`, `image`, `qcow2`).
- **Contract Testing**: Validates **JSON schema compliance** for progress records (e.g., `ProgressRecord` fields: `ts`, `event`, `phase`, `pipeline`, `stage`, `step`, `total`, `elapsed_s`, `message`).
- **Mutation Testing**: Uses **Mutant** to ensure test suite robustness (configured in `.mutant.yml`).

**Example Test (Parser)**:
```ruby
it "emits one record per non-empty line plus the result" do
  expect(records.size).to eq(1699)
end
```
Sources: [spec/osbuild_progress/parser_spec.rb](spec/osbuild_progress/parser_spec.rb#L1-L50), [spec/spec_helper.rb](spec/spec_helper.rb#L1-L29), [.mutant.yml](.mutant.yml#L1-L12)

### **2.3. Execution**
```bash
bundle exec rspec --format json  # CI-friendly output
bundle exec rspec spec/osbuild_progress/parser_spec.rb  # Targeted suite
bundle exec mutant run  # Mutation testing
```
Sources: [Justfile](Justfile#L200-L205), [features/quality_gates.feature](features/quality_gates.feature#L7-L12)

---

## **3. Cucumber: Behavior-Driven Integration Testing**
**Purpose**: Validate **end-to-end workflows** by driving **Ansible playbooks** against a **stub image-builder** and asserting on **progress file parsing**, **module behavior**, and **viewer interactions**.

### **3.1. Feature Files**
| **Feature**               | **File**                          | **Scope**                                                                 |
|---------------------------|-----------------------------------|---------------------------------------------------------------------------|
| Parser CLI                | `features/parser_cli.feature`     | CLI argument handling, file I/O, symlink safety                          |
| Progress Parser           | `features/progress_parser.feature`| Fixture parsing, record validation, edge cases                           |
| Playbook Build            | `features/playbook_build.feature` | Async build execution, poll line rendering, Ansible module integration   |
| Progress File             | `features/progress_file.feature`  | File creation, symlink management, JSONL format compliance               |
| Module Contract           | `features/module_contract.feature`| Ansible module argument validation, error handling                       |
| Viewer                    | `features/viewer.feature`         | TUI rendering, multi-host panels, SSH connectivity                       |
| Provisioning              | `features/provisioning.feature`   | Builder host setup, gem installation, file permissions                   |
| Misuse Boundaries         | `features/misuse_boundaries.feature`| STRIDE threat modeling (tampering, DoS, privilege escalation)          |
| Quality Gates             | `features/quality_gates.feature`  | Test coverage, linting (rubocop, ansible-lint)                          |
| Readme Schema             | `features/readme_schema.feature`   | Documentation accuracy, schema validation                                |

### **3.2. Key Patterns**
- **Stub Image-Builder**: A **fake `image-builder`** (`features/support/stubs/image_builder_stub`) replays **pre-captured logs** (`success.log`, `failure.log`) to simulate builds.
  - Enables **deterministic testing** without real builds (which take **hours**).
- **Step Definitions**: Reusable steps in `features/step_definitions/`:
  - `common_steps.rb`: File system operations, command execution.
  - `parser_steps.rb`: Progress file parsing, record validation.
  - `playbook_steps.rb`: Ansible playbook execution, module invocation.
  - `viewer_steps.rb`: TUI interaction, panel rendering.
- **STRIDE Security Testing**: Explicit scenarios for **tampering**, **DoS**, and **privilege escalation** (e.g., symlink attacks, template injection).
  - Example: `"The CLI refuses to write through a symlink at --file"` (prevents **arbitrary file writes**).

**Example Scenario (Parser CLI)**:
```gherkin
Scenario: The CLI passes input through unchanged and writes the progress file
  When I pipe the prefix-stripped fixture "success.log" into `osbuild-progress-parse --file <log_dir>/manual-1700000000.progress.jsonl --link <log_dir>/current.progress.jsonl`
  Then the command exits with status 0
  And its stdout is byte-identical to the prefix-stripped fixture "success.log"
  And "<log_dir>/manual-1700000000.progress.jsonl" has 1699 lines
```
Sources: [features/parser_cli.feature](features/parser_cli.feature#L1-L50), [features/step_definitions/parser_cli_steps.rb](features/step_definitions/parser_cli_steps.rb#L1-L50), [features/support/env.rb](features/support/env.rb#L1-L50)

### **3.3. Execution**
```bash
bundle exec cucumber --tags "@parser"  # Run parser-specific scenarios
bundle exec cucumber --tags "@fact"   # Run factual (non-hypothetical) scenarios
bundle exec cucumber --tags "@stride" # Run security-focused scenarios
```
Sources: [Justfile](Justfile#L205-L210), [features/quality_gates.feature](features/quality_gates.feature#L13-L18)

---

## **4. pytest: Python Unit Testing**
**Purpose**: Validate **intent-driven generation**, **blueprint composition**, **package tracking**, and **disk sizing** logic.

### **4.1. Test Suites**
| **Suite**                          | **File**                          | **Focus**                                                                 |
|------------------------------------|-----------------------------------|---------------------------------------------------------------------------|
| Intent Validation                  | `tests/test_intent.py`             | Schema compliance, blueprint generation, user/credential handling       |
| Intent Parity                      | `tests/test_intent_parity.py`      | Cross-blueprint consistency, hardening profiles                           |
| Component Fragments                | `tests/test_component_fragments.py`| Modular blueprint composition, fragment reuse                           |
| Component Parity                   | `tests/test_component_parity.py`   | Component version alignment across distros                              |
| Disk Sizing                        | `tests/test_disk_sizing.py`        | Volume layout calculations, size constraints                              |
| Package Tracker                    | `tests/test_package_tracker.py`    | Dependency resolution, repo hygiene, component isolation                 |
| Manifest                           | `tests/test_manifest.py`           | Image manifest generation, package lists                                 |
| OpenSCAP Tailoring                 | `tests/test_openscap_tailoring.py` | Compliance profile customization (CIS, PCI-DSS, HIPAA)                   |
| Repo Hygiene                       | `tests/test_repo_hygiene.py`       | Repository metadata validation, duplicate detection                      |
| VM Install                         | `tests/test_vm_install.py`          | ISO installation in QEMU/KVM, firstboot validation                       |
| Journal Remote E2E                 | `tests/test_journal_remote_e2e.py` | Remote logging with mTLS, journal forwarding                             |

### **4.2. Key Patterns**
- **Fixture Generation**: Uses `tests/generate.yml` to **pre-generate intents** for testing (avoids **4-hour builds**).
- **Parameterized Testing**: Leverages `pytest.mark.parametrize` to test **all example intents** (`profiles/examples/*.yml`).
- **Schema Validation**: Validates **every intent** against `schema/intent.schema.json` using `jsonschema`.
- **Temporary Directories**: Uses `pytest` fixtures (e.g., `generated`) to **isolate file system operations**.

**Example Test (Intent Validation)**:
```python
@pytest.mark.parametrize("example", EXAMPLES, ids=EXAMPLE_IDS)
def test_example_intents_validate(example):
    jsonschema.Draft7Validator(SCHEMA).validate(load_intent(example))
```
Sources: [tests/test_intent.py](tests/test_intent.py#L1-L50), [tests/conftest.py](tests/conftest.py#L1-L18)

### **4.3. Execution**
```bash
.venv/bin/python -m pytest tests/  # Full suite
.venv/bin/python -m pytest tests/test_intent.py -v  # Targeted suite
```
Sources: [Justfile](Justfile#L210-L215), [requirements.txt](requirements.txt#L1-L13)

---

## **5. BATS: Bash Infrastructure Testing**
**Purpose**: Validate **Ansible role hygiene**, **shell script correctness**, and **infrastructure provisioning**.

### **5.1. Test Structure**
- **Role Tests**: Located in `roles/osbuild/tests/` (if present).
  - **BATS Tests**: Validate **task idempotency**, **file permissions**, and **dependency installation**.
  - **Validation Playbooks**: `roles/osbuild/tests/validate_*.yml` (e.g., `validate_kickstart.yml`).
- **Shell Scripts**: Validated via `shellcheck` (integrated in `just lint`).

### **5.2. Key Patterns**
- **Ansible-Lint**: Enforces **playbook style** (e.g., `yaml`, `key_order`).
- **Shellcheck**: Validates **shell scripts** for syntax errors and anti-patterns.
- **Idempotency Testing**: Ensures **Ansible tasks** can run **twice without changes**.

**Example (Justfile Integration)**:
```bash
just test-bats    # Run BATS tests for the osbuild role
just test-role   # Run validation playbooks
just lint        # Run ansible-lint + rubocop + shellcheck
```
Sources: [Justfile](Justfile#L215-L225), [.rubocop.yml](.rubocop.yml#L1-L40)

---
---
## **6. Test Execution Workflows**
### **6.1. Local Development**
| **Command**               | **Purpose**                                                                 | **Scope**                          |
|---------------------------|-----------------------------------------------------------------------------|------------------------------------|
| `just test-ruby`          | Run RSpec suite                                                             | Ruby unit tests                    |
| `just test-features`      | Run Cucumber features                                                       | Integration tests                  |
| `just test-py`            | Run pytest suite                                                            | Python unit tests                  |
| `just test-bats`          | Run BATS tests (if available)                                               | Infrastructure tests               |
| `just test-role`          | Run Ansible validation playbooks                                            | Role hygiene                       |
| `just lint`               | Run rubocop, ansible-lint, shellcheck                                       | Code quality                       |
| `just test`               | Run **all test suites**                                                     | Full validation                    |

### **6.2. CI/CD Pipeline**
- **Lint Stage**: `just ci-lint` (linting + Justfile format validation).
- **Test Stage**: `just ci-test` (all test suites).
- **Mutation Testing**: `just mutant` (optional, not in `ci-test`).

**Example CI Command**:
```bash
just ci-lint && just ci-test
```
Sources: [Justfile](Justfile#L220-L230)

---
---
## **7. Test Data & Fixtures**
### **7.1. Progress Log Fixtures**
| **Fixture**       | **File**                              | **Purpose**                                                                 |
|-------------------|---------------------------------------|-----------------------------------------------------------------------------|
| Success Log        | `spec/fixtures/image_builder/success.log` | Baseline for **successful builds** (1699 lines, 22 stages).              |
| Failure Log        | `spec/fixtures/image_builder/failure.log` | Baseline for **failed builds** (exit code 1).                              |
| Capture Notes      | `spec/fixtures/image_builder/capture-notes.txt` | Provenance metadata (host, image-builder version, command).               |

**Fixture Provenance**:
- Captured from **real builds** (image-builder v85).
- **Prefix-stripped**: Each line has a **29-character timestamp prefix** removed before parsing.
- **Exit Codes**: Stored in `spec/fixtures/image_builder/{success,failure}.exit`.

Sources: [features/qa-procedure.md](features/qa-procedure.md#L50-L60), [features/progress_parser.feature](features/progress_parser.feature#L1-L50)

### **7.2. Intent Fixtures**
- **Examples**: `profiles/examples/*.yml` (e.g., `rocky-10-2-workstation-openscap-cis-l2-workstation.yml`).
- **Schema**: `schema/intent.schema.json` (validates all intents).

---
---
## **8. Security Testing (STRIDE)**
The **misuse boundaries** are explicitly tested for **STRIDE** threats:

| **Threat**               | **Category**          | **Test Scenario**                                                                 | **File**                          |
|--------------------------|-----------------------|-----------------------------------------------------------------------------------|-----------------------------------|
| Symlink Attacks          | Tampering             | CLI refuses to write through symlinks (`--file`).                                | `features/misuse_boundaries.feature` |
| Template Injection       | Tampering             | Progress records with Jinja syntax are **not evaluated**.                         | `features/misuse_boundaries.feature` |
| DoS via Malformed Input  | Denial of Service     | Truncated/non-JSON progress lines **do not crash** the poll task.                 | `features/misuse_boundaries.feature` |
| Privilege Escalation     | Elevation of Privilege| Copied `.gem` files land in **root-owned directories** with `0644` permissions.     | `features/provisioning.feature`   |
| Path Traversal           | Tampering             | Viewer **rejects unknown hosts** before SSH connection.                            | `features/viewer.feature`         |

Sources: [features/misuse_boundaries.feature](features/misuse_boundaries.feature#L1-L50), [features/provisioning.feature](features/provisioning.feature#L1-L50)

---
---
## **9. Quality Gates**
The project enforces **automated quality gates** to prevent regressions:

| **Gate**               | **Tool**       | **Command**                                      | **Purpose**                                                                 |
|------------------------|----------------|--------------------------------------------------|-----------------------------------------------------------------------------|
| Ruby Linting           | rubocop        | `bundle exec rubocop`                            | Enforce Ruby style (e.g., `TargetRubyVersion: 3.3`).                       |
| Ansible Linting        | ansible-lint   | `ansible-lint roles/osbuild/tasks/*.yml`         | Enforce playbook style (e.g., `yaml`, `key_order`).                        |
| Shell Linting          | shellcheck     | `just lint` (via `_shellcheck`)                  | Validate shell scripts for syntax errors.                                  |
| Test Coverage          | SimpleCov      | `bundle exec rspec --format json`                | Ensure **100% coverage** of critical paths (parser, module, CLI).           |
| Mutation Testing       | Mutant         | `bundle exec mutant run`                         | Ensure tests **catch all mutations** (configured for `spec/osbuild_progress`). |

**Example (Quality Gate Feature)**:
```gherkin
Scenario: RSpec covers the parser, module, parser CLI and viewer model
  When I run `bundle exec rspec --format json`
  Then the command exits with status 0
  And the run has examples whose file paths include:
    | spec/osbuild_progress/parser_spec.rb         |
    | spec/osbuild_image_build_module_spec.rb      |
```
Sources: [features/quality_gates.feature](features/quality_gates.feature#L1-L33), [.mutant.yml](.mutant.yml#L1-L12)

---
---
## **10. Manual QA Procedure**
For **real-world validation**, the project includes a **manual QA procedure** (`features/qa-procedure.md`) covering:
1. **Preconditions**: Local tests (`rspec`, `cucumber`) and SSH connectivity.
2. **Provisioning**: Install tasks on builder hosts (`gir`, `tinybot`).
3. **Live Builds**: Multi-host builds with **live progress viewer** (`bin/osbuild-progress`).
4. **Failure Paths**: Build failures, network interruptions, SSH restarts.
5. **Fixture Provenance**: Verify fixtures match **current image-builder version**.

**Key Commands**:
```bash
# Preflight
bundle exec rspec && bundle exec cucumber

# Live monitoring
bundle exec bin/osbuild-progress gir tinybot

# Build execution
ansible-playbook -i inventory/hosts.yml playbooks/build.yml --limit builder
```
Sources: [features/qa-procedure.md](features/qa-procedure.md#L1-L61)

---
---
## **11. Cross-Referenced Documentation**
For deeper dives into related topics, refer to:
- **[Validating Intents Against Schema](5-validating-intents-against-schema)**: Schema validation rules and examples.
- **[Running Test Suites](6-running-test-suites)**: Step-by-step test execution guides.
- **[Progress File Parsing and JSON Lines Format](16-progress-file-parsing-and-json-lines-format)**: Technical details on the JSONL format.
- **[Live Build Progress Viewer (TUI)](15-live-build-progress-viewer-tui)**: Viewer architecture and usage.
- **[Ansible Role Inversion Pattern for Bootc](14-ansible-role-inversion-pattern-for-bootc)**: Role design patterns.

---
---
## **12. Summary of Key Files**
| **Category**            | **File**                          | **Purpose**                                                                 |
|-------------------------|-----------------------------------|-----------------------------------------------------------------------------|
| **Ruby Dependencies**   | `Gemfile`                         | Declares `rspec`, `cucumber`, `mutant`, `simplecov`.                       |
| **Python Dependencies** | `requirements.txt`                | Declares `pytest`, `jsonschema`, `pykickstart`.                            |
| **Test Orchestration**  | `Justfile`                        | Centralized test execution (`test-ruby`, `test-features`, `test-py`).     |
| **Ruby Test Config**    | `spec/spec_helper.rb`             | RSpec configuration (fixtures, encoding, load paths).                      |
| **Cucumber Config**     | `features/support/env.rb`        | Shared step helpers, fixture paths, stub setup.                           |
| **Lint Config**         | `.rubocop.yml`                    | Ruby style rules (e.g., `TargetRubyVersion: 3.3`).                        |
| **Mutation Config**     | `.mutant.yml`                     | Mutation testing scope (focused on `spec/osbuild_progress`).              |

---
**Final Note**: This testing strategy ensures **deterministic validation** of the **osbuild** pipeline while accommodating **real-world complexity** (e.g., multi-host builds, security threats). The **combination of RSpec, Cucumber, pytest, and BATS** provides **comprehensive coverage** across **unit**, **integration**, and **infrastructure** layers.