The **Intent Schema** defines the declarative contract for building unattended installer ISOs in the OSBuild Image Builder. It enforces structural, semantic, and security constraints to ensure deterministic, compliant, and reproducible builds. This page details the schema's architecture, validation rules, and their enforcement mechanisms.

---

## Schema Architecture and Core Principles

The schema is a **JSON Schema Draft 7** document (`schema/intent.schema.json`) that validates a single top-level `intent` object. It adheres to **three core principles**:

1. **Determinism**: Every field has a default or is required, ensuring identical inputs produce identical outputs.
2. **Security by Default**: Hardening profiles, password policies, and disk encryption are enforced or strongly encouraged.
3. **Fail-Fast Validation**: Invalid intents are rejected before any build task executes, preventing partial or corrupted builds.

The schema is **self-describing**: its `description` field clarifies its purpose and usage pattern:
> *"One installer ISO for one workstation. Pass the file with `ansible-playbook playbooks/build.yml -e @profiles/<name>.yml`; the file holds a single top-level key, `intent`."*

**Architectural Diagram**:
```mermaid
graph TD
    A[Intent YAML] -->|Validated Against| B[schema/intent.schema.json]
    B -->|Pass| C[playbooks/build.yml]
    B -->|Fail| D[Error: Field-Specific Messages]
    C --> E[roles/osbuild/tasks/intent.yml]
    E --> F[Map to Role Variables]
    E --> G[Assert Component Existence]
    E --> H[Assert Hardening Requirements]
```

Sources: [schema/intent.schema.json](schema/intent.schema.json#L1-L10), [playbooks/build.yml](playbooks/build.yml#L20-L25), [roles/osbuild/tasks/intent.yml](roles/osbuild/tasks/intent.yml#L1-L10)

---

## Schema Structure and Field Specifications

### Top-Level Required Fields
The schema enforces **7 mandatory fields** at the root of the `intent` object. Omitting any of these triggers a validation error with the field's path (e.g., `intent.distro`).

| Field | Type | Purpose | Constraints | Example |
|-------|------|---------|-------------|---------|
| `name` | string | Blueprint name; used for output files (`<name>.toml`, `build-<name>.sh`, `<name>-<commit>.iso`) | Pattern: `^[a-z0-9][a-z0-9._-]{0,99}$` | `rocky-10-2-workstation` |
| `distro` | string | Target distribution (must match `image-builder list` names) | Pattern: `^(rocky-(9\|10)\.[0-9]+\|almalinux-(9\|10)\.[0-9]+\|fedora-[0-9]+)$` | `rocky-10.2` |
| `arch` | string | Target architecture | Enum: `["x86_64"]` | `x86_64` |
| `hostname` | string | Machine hostname | Pattern: `^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$` | `syncopated-dx` |
| `components` | array | List of component names (excluding `openscap-*`, which are auto-added) | Min items: 1; unique; pattern: `^(?!openscap-)[a-z0-9][a-z0-9-]*$` | `["base", "gnome-desktop"]` |
| `hardening` | string | OpenSCAP profile for compliance | Enum: `["none", "cis-l2-workstation", "pci-dss", "hipaa"]` | `cis-l2-workstation` |
| `locale` | object | Localization settings | Required: `language`, `keyboard`, `timezone` | `{language: "en_US.UTF-8", keyboard: "us", timezone: "America/New_York"}` |

Sources: [schema/intent.schema.json](schema/intent.schema.json#L12-L18), [schema/intent.schema.json](schema/intent.schema.json#L20-L80)

---

### Optional Top-Level Fields
Optional fields provide **customization hooks** for advanced use cases. All have sensible defaults.

| Field | Type | Default | Purpose | Constraints |
|-------|------|---------|---------|-------------|
| `version` | integer | `1` | Schema version (currently fixed) | Const: `1` |
| `description` | string | — | Blueprint description | Max length: 200; pattern: `^[^"\\\n]*$` |
| `disk` | object | — | Disk configuration (required for hardened builds) | See [Disk Configuration](#disk-configuration) |
| `users` | array | — | Users to create (required for hardened builds) | See [User Configuration](#user-configuration) |
| `password_min_length` | integer | Profile-dependent (14 for CIS, 12 for PCI-DSS) | Minimum password length for hardening | Range: 6–64 |
| `root` | object | `{enabled: false}` | Root account settings | See [Root Configuration](#root-configuration) |
| `remote_logging` | object | `{enabled: false}` | Journal remote logging with mTLS | See [Remote Logging](#remote-logging) |
| `extra_packages` | array | `[]` | Additional packages to install | Unique; pattern: `^@?[A-Za-z0-9][A-Za-z0-9._+-]*$` |
| `package_pins` | object | `{}` | Package version constraints | Keys/values: pattern `^[A-Za-z0-9.*:~^_+-]+$` |
| `kickstart_mode` | string | `"text"` | Anaconda installer UI mode | Enum: `["text", "cmdline", "graphical"]` |

Sources: [schema/intent.schema.json](schema/intent.schema.json#L82-L180)

---

## Disk Configuration
The `disk` object defines the target disk layout and encryption. It is **required for hardened builds** (`hardening != "none"`).

| Field | Type | Default | Purpose | Constraints |
|-------|------|---------|---------|-------------|
| `size_gib` | integer | — | Declared disk size in GiB (1 GiB = 1024³ bytes) | **Required**; min: 32; max: 65536 |
| `encrypt` | boolean | `false` | Enable LUKS encryption on the physical volume | — |
| `tmp` | string | `"tmpfs"` | `/tmp` storage type | Enum: `["tmpfs", "lv"]` |
| `serial` | string | — | Required disk serial (aborts install if mismatch) | Pattern: `^[A-Za-z0-9._-]{1,64}$` |

**Validation Rule**:
If `hardening` is set to a profile (`cis-l2-workstation`, `pci-dss`, `hipaa`), the schema **requires** `disk` to be present with a valid `size_gib`.
**Enforcement**:
The `allOf` clause in the schema dynamically enforces this:
```json
{
  "if": {"properties": {"hardening": {"enum": ["cis-l2-workstation", "pci-dss", "hipaa"]}}},
  "then": {"required": ["disk", "users"]}
}
```
Additionally, `roles/osbuild/tasks/intent.yml` asserts:
```yaml
- name: Assert hardened builds specify disk and users
  ansible.builtin.assert:
    that:
      - intent.disk is defined
      - intent.disk.size_gib is defined
      - intent.disk.size_gib | int > 0
      - intent.users is defined
      - intent.users | length > 0
```

Sources: [schema/intent.schema.json](schema/intent.schema.json#L85-L110), [roles/osbuild/tasks/intent.yml](roles/osbuild/tasks/intent.yml#L100-L110)

---

## User Configuration
The `users` array defines the installer-created users. It is **required for hardened builds** and must contain at least one user.

| Field | Type | Default | Purpose | Constraints |
|-------|------|---------|---------|-------------|
| `name` | string | — | Username | **Required**; pattern: `^[a-z_][a-z0-9_-]{0,31}$`; **cannot** be system users (`root`, `bin`, `daemon`, etc.) |
| `gecos` | string | — | User description (GECOS field) | **Required**; max length: 100; pattern: `^[^"':,\\\n]*$` |
| `groups` | array | `[]` | Supplementary groups | Unique; pattern: `^[a-z_][a-z0-9_-]{0,31}$` |
| `uid` | integer | — | User ID | Range: 1000–60000 |
| `ssh_pubkey` | string | — | SSH public key | Pattern: `^(ssh-(ed25519\|rsa)\|ecdsa-sha2-nistp(256\|384\|521)\|sk-(ssh-ed25519\|ecdsa-sha2-nistp256)@openssh\.com) [A-Za-z0-9+/=]+( [^"\\\n]*)?$` |

**Validation Rule**:
The first user's `uid` **must be 1000** (or unset, defaulting to 1000) for deterministic Ansible resolution in `local.yml` (which reads `/etc/syncopated-user.conf` for `uid 1000`).
**Enforcement**:
```yaml
- name: Assert first user has uid 1000 for deterministic Ansible resolution
  ansible.builtin.assert:
    that: intent.users[0].uid | default(1000) == 1000
```

Sources: [schema/intent.schema.json](schema/intent.schema.json#L112-L140), [roles/osbuild/tasks/intent.yml](roles/osbuild/tasks/intent.yml#L112-L120)

---

## Root Configuration
The `root` object controls the root account behavior.

| Field | Type | Default | Purpose | Constraints |
|-------|------|---------|---------|-------------|
| `enabled` | boolean | `false` | Enable root account with initial password | — |

**Behavior**:
- If `enabled: false` (default), the root account is **locked**, and administration is performed via `sudo`.
- If `enabled: true`, the root account is assigned the **initial password** (default: `"syncopated"`) and must change it at first login.

Sources: [schema/intent.schema.json](schema/intent.schema.json#L142-L150)

---

## Remote Logging
The `remote_logging` object configures **systemd-journal-upload** with **mTLS** for shipping logs (including audit events) to a remote host.

| Field | Type | Default | Purpose | Constraints |
|-------|------|---------|---------|-------------|
| `enabled` | boolean | `false` | Enable remote logging | — |
| `url` | string | — | Remote log host URL | **Required if enabled**; pattern: `^https://[^/\\s"]+(/[^\\s"]*)?$` |
| `ca_cert` | string | — | CA certificate (PEM text or path) | **Required if enabled**; min length: 1 |
| `client_cert` | string | — | Client certificate (PEM text or path) | **Required if enabled**; min length: 1 |
| `client_key` | string | — | Client private key (PEM text or path) | **Required if enabled**; min length: 1 |

**Validation Rule**:
If `enabled: true`, the schema **requires** `url`, `ca_cert`, `client_cert`, and `client_key` via a conditional `if`/`then` clause.

Sources: [schema/intent.schema.json](schema/intent.schema.json#L152-L170)

---
---
## Conditional Validation Rules
The schema uses **JSON Schema's `allOf`** to enforce **cross-field dependencies**:

1. **Hardened Builds Require Disk and Users**:
   If `hardening` is set to a profile (`cis-l2-workstation`, `pci-dss`, `hipaa`), the schema **requires** `disk` and `users` to be present.
   **Rationale**: Hardened builds need explicit disk layouts for compliant partitioning and users for audit trails.

2. **Non-Interactive Mode Requires Disk and Users**:
   If `kickstart_mode` is `cmdline` (completely non-interactive), the schema **requires** `disk` and `users` to avoid prompts.
   **Rationale**: `cmdline` mode cannot handle interactive prompts (e.g., LUKS passphrase, user creation).

**Schema Implementation**:
```json
"allOf": [
  {
    "if": {
      "properties": {"hardening": {"enum": ["cis-l2-workstation", "pci-dss", "hipaa"]}},
      "required": ["hardening"]
    },
    "then": {
      "properties": {"distro": {"pattern": "^(rocky|almalinux)-10\\.[0-9]+$"}},
      "required": ["disk", "users"]
    }
  },
  {
    "if": {
      "properties": {"kickstart_mode": {"const": "cmdline"}},
      "required": ["kickstart_mode"]
    },
    "then": {
      "required": ["disk", "users"]
    }
  }
]
```

Sources: [schema/intent.schema.json](schema/intent.schema.json#L172-L190)

---
---
## Validation Enforcement Workflow

The validation process occurs in **two stages**:

### Stage 1: Schema Validation (JSON Schema)
- **Location**: `roles/osbuild/tasks/intent.yml`
- **Tool**: `ansible.utils.validate` with `engine: ansible.utils.jsonschema`
- **Input**: The `intent` object from the profile file.
- **Output**: A list of validation errors with **field paths** (e.g., `intent.disk.size_gib`).
- **Behavior**:
  - If validation fails, the playbook **fails immediately** with a message listing all offending fields.
  - The task uses `no_log: true` to avoid leaking sensitive data (e.g., `remote_logging` keys).

**Example Error Output**:
```
The intent does not match schema/intent.schema.json:
  - intent.disk.size_gib: 10 is less than the minimum of 32
  - intent.hardening: 'stig' is not one of ['none', 'cis-l2-workstation', 'pci-dss', 'hipaa']
  - intent.colour: 'red' was unexpected
```

Sources: [roles/osbuild/tasks/intent.yml](roles/osbuild/tasks/intent.yml#L15-L30)

### Stage 2: Semantic Assertions (Ansible)
After schema validation, the playbook performs **semantic assertions** to enforce **business logic** not expressible in JSON Schema:

1. **Component Existence**:
   Asserts that every component in `intent.components` has a corresponding file in `roles/osbuild/files/<distro>/<major>/<arch>/components/<name>.yml`.
   **Example Error**:
   ```
   intent.components: 'nvidia-cuda' has no component file for rocky-10.2
   (roles/osbuild/files/rocky/10/x86_64/components/nvidia-cuda.yml).
   ```

2. **Hardened Build Requirements**:
   Asserts that hardened builds (`hardening != "none"`) have `disk` and `users` defined.

3. **First User UID**:
   Asserts that the first user's `uid` is `1000` (or unset) for deterministic Ansible resolution.

Sources: [roles/osbuild/tasks/intent.yml](roles/osbuild/tasks/intent.yml#L80-L120)

---
---
## Example Intents and Validation

The repository includes **example intents** in `profiles/examples/` that cover all supported distributions and hardening profiles. Each example is **validated against the schema** in the test suite (`tests/test_intent.py`).

| Example | Distro | Hardening | Key Features |
|---------|--------|-----------|--------------|
| `rocky-10-2-workstation-openscap-cis-l2-workstation.yml` | Rocky 10.2 | CIS L2 Workstation | Full hardening, disk encryption, tmpfs `/tmp` |
| `almalinux-10-2-workstation-nvidia.yml` | AlmaLinux 10.2 | none | NVIDIA CUDA, no hardening |
| `fedora-44-workstation.yml` | Fedora 44 | none | Minimal workstation, graphical install |

**Test Coverage**:
- **Positive Tests**: All examples in `profiles/examples/` are validated to pass schema checks.
- **Negative Tests**: The test suite (`test_schema_rejects_bad_intents_naming_the_field`) verifies that invalid intents (e.g., missing `disk`, invalid `hardening` values) are rejected with **precise field paths**.

Sources: [profiles/examples/rocky-10-2-workstation-openscap-cis-l2-workstation.yml](profiles/examples/rocky-10-2-workstation-openscap-cis-l2-workstation.yml#L1-L47), [tests/test_intent.py](tests/test_intent.py#L20-L50)

---
---
## Common Validation Errors and Fixes

| Error | Cause | Fix |
|-------|-------|-----|
| `intent.disk.size_gib: 10 is less than the minimum of 32` | Disk size too small | Set `disk.size_gib` to at least `32`. |
| `intent.hardening: 'stig' is not one of [...]` | Invalid hardening profile | Use `none`, `cis-l2-workstation`, `pci-dss`, or `hipaa`. |
| `intent.components.0: 'openscap-hipaa' does not match pattern` | `openscap-*` components are auto-added | Remove `openscap-*` from `components`; they are added automatically based on `hardening`. |
| `intent.users.0.name: 'root' is not allowed` | System user in `users` | Use a non-system username (e.g., `syncopated`). |
| `intent.remote_logging: 'url' is a required property` | Missing `url` for enabled remote logging | Provide `url`, `ca_cert`, `client_cert`, and `client_key`. |
| `intent.hostname: 'Bad_Host' does not match pattern` | Invalid hostname | Use lowercase alphanumeric + hyphens (e.g., `syncopated-dx`). |

Sources: [tests/test_intent.py](tests/test_intent.py#L52-L80)

---
---
## Schema Evolution and Versioning
The schema is **versioned** via the `version` field (currently fixed to `1`). Future versions may:
- Support additional architectures (e.g., `aarch64`).
- Add new hardening profiles (e.g., `stig`).
- Introduce new fields for emerging use cases (e.g., `bootc` builds).

**Backward Compatibility**:
- The schema uses `additionalProperties: false` to **reject unknown fields**, ensuring strict validation.
- New fields will be **optional** with sensible defaults to avoid breaking existing intents.

Sources: [schema/intent.schema.json](schema/intent.schema.json#L1-L5)

---
---
## Next Steps
- **Validate Your Intent**: Run `ansible-playbook playbooks/build.yml -e @profiles/<name>.yml` to validate your intent against the schema.
- **Explore Examples**: Study the example intents in `profiles/examples/` to understand valid configurations.
- **Deep Dive into Components**: Learn how components are structured and selected in [Component-Based Blueprint Composition](9-component-based-blueprint-composition).
- **Understand Hardening**: See how hardening profiles are applied in [OpenSCAP Hardening Profiles (CIS, PCI-DSS, HIPAA)](10-openscap-hardening-profiles-cis-pci-dss-hipaa).