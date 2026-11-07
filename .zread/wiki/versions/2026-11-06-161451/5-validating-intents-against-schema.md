This guide explains how **OSBuild Image Builder** validates build intents against the JSON Schema (`schema/intent.schema.json`) before generating blueprints, kickstart files, or ISO images. Validation is the **first step** in the build pipeline and ensures structural correctness, field constraints, and conditional requirements are met.

---

## **Validation Architecture Overview**

The validation process follows a **three-stage pipeline**:

1. **Schema Validation**: JSON Schema (Draft 7) enforces field types, patterns, and constraints.
2. **Conditional Validation**: Schema-level `allOf` rules enforce requirements based on `hardening` or `kickstart_mode`.
3. **Runtime Assertions**: Ansible tasks verify component existence, disk/user requirements for hardened builds, and UID constraints.

```mermaid
flowchart TD
    A[Profile YAML with intent] --> B[playbooks/build.yml]
    B --> C[roles/osbuild/tasks/intent.yml]
    C --> D[ansible.utils.validate\nwith schema/intent.schema.json]
    D -->|Valid| E[Map intent to role variables]
    D -->|Invalid| F[Fail with field-specific errors]
    E --> G[Component existence checks]
    G -->|Valid| H[Hardened build assertions]
    G -->|Invalid| F
    H -->|Valid| I[Generate blueprint & build script]
    H -->|Invalid| F
```

Sources: [playbooks/build.yml](playbooks/build.yml#L20-L25), [roles/osbuild/tasks/intent.yml](roles/osbuild/tasks/intent.yml#L1-L128)

---

## **Schema Structure and Field Constraints**

The intent schema (`schema/intent.schema.json`) defines **required fields**, **types**, **patterns**, and **conditional rules** for build intents. Below is a breakdown of the **core fields** and their constraints:

### **Required Top-Level Fields**
| Field | Type | Description | Constraints |
|-------|------|-------------|-------------|
| `name` | string | Blueprint name (used for output files) | Pattern: `^[a-z0-9][a-z0-9._-]{0,99}$` |
| `distro` | string | Target distribution | Pattern: `^(rocky-(9\|10)\.[0-9]+\|almalinux-(9\|10)\.[0-9]+\|fedora-[0-9]+)$` |
| `arch` | string | Architecture | Enum: `["x86_64"]` |
| `hostname` | string | Machine hostname | Pattern: `^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$` |
| `components` | array | List of component names | Min items: 1, unique, pattern: `^(?!openscap-)[a-z0-9][a-z0-9-]*$` |
| `hardening` | string | OpenSCAP profile | Enum: `["none", "cis-l2-workstation", "pci-dss", "hipaa"]` |
| `locale` | object | Language, keyboard, timezone | Required: `language`, `keyboard`, `timezone` |

Sources: [schema/intent.schema.json](schema/intent.schema.json#L12-L20)

---

### **Optional Top-Level Fields**
| Field | Type | Default | Constraints |
|-------|------|---------|-------------|
| `version` | integer | — | Const: `1` |
| `description` | string | — | Max length: 200, pattern: `^[^"\\\n]*$` |
| `disk` | object | — | Required for hardened builds or `cmdline` kickstart |
| `users` | array | — | Required for hardened builds or `cmdline` kickstart |
| `password_min_length` | integer | — | Min: 6, max: 64 (only checked for `cis-l2-workstation`/`pci-dss`) |
| `root` | object | `{enabled: false}` | `enabled`: boolean |
| `remote_logging` | object | `{enabled: false}` | If `enabled: true`, requires `url`, `ca_cert`, `client_cert`, `client_key` |
| `extra_packages` | array | `[]` | Unique items, pattern: `^@?[A-Za-z0-9][A-Za-z0-9._+-]*$` |
| `package_pins` | object | `{}` | Key: package name, value: version expression |
| `kickstart_mode` | string | `"text"` | Enum: `["text", "cmdline", "graphical"]` |

Sources: [schema/intent.schema.json](schema/intent.schema.json#L21-L180)

---

### **Disk Configuration Fields**
| Field | Type | Default | Constraints |
|-------|------|---------|-------------|
| `size_gib` | integer | — | **Required**, min: 32, max: 65536 |
| `encrypt` | boolean | `false` | LUKS encryption flag |
| `tmp` | string | `"tmpfs"` | Enum: `["tmpfs", "lv"]` |
| `serial` | string | — | Pattern: `^[A-Za-z0-9._-]{1,64}$` |

Sources: [schema/intent.schema.json](schema/intent.schema.json#L40-L60)

---
### **User Configuration Fields**
| Field | Type | Default | Constraints |
|-------|------|---------|-------------|
| `name` | string | — | Pattern: `^[a-z_][a-z0-9_-]{0,31}$`, **not** `root`, `bin`, `daemon`, `adm`, `nobody` |
| `gecos` | string | — | Max length: 100, pattern: `^[^"'\\:\n]*$` |
| `groups` | array | `[]` | Unique items, pattern: `^[a-z_][a-z0-9_-]{0,31}$` |
| `uid` | integer | — | Min: 1000, max: 60000 |
| `ssh_pubkey` | string | — | Pattern: `^(ssh-(ed25519\|rsa)\|ecdsa-sha2-nistp(256\|384\|521)\|sk-(ssh-ed25519\|ecdsa-sha2-nistp256)@openssh\.com) [A-Za-z0-9+/=]+( [^"\\\n]*)?$` |

Sources: [schema/intent.schema.json](schema/intent.schema.json#L65-L90)

---
### **Locale Configuration Fields**
| Field | Type | Constraints |
|-------|------|-------------|
| `language` | string | Pattern: `^[A-Za-z]{2,3}(_[A-Z]{2})?(\.[A-Za-z0-9-]+)?(@[a-z]+)?$` |
| `keyboard` | string | Pattern: `^[A-Za-z0-9_-]+(\\([A-Za-z0-9_-]+\\))?$` |
| `timezone` | string | Pattern: `^[A-Za-z0-9_+-]+(/[A-Za-z0-9_+-]+)*$` |

Sources: [schema/intent.schema.json](schema/intent.schema.json#L105-L115)

---
## **Conditional Validation Rules**

The schema enforces **context-dependent requirements** using `allOf`:
1. **Hardened Builds** (`hardening != "none"`):
   - Require `distro` to be an **EL 10** distribution (e.g., `rocky-10.2`, `almalinux-10.3`).
   - Require `disk` and `users` to be explicitly defined.
2. **Non-Interactive Kickstart** (`kickstart_mode: "cmdline"`):
   - Require `disk` and `users` to be explicitly defined.

```json
"allOf": [
  {
    "if": { "properties": { "hardening": { "enum": ["cis-l2-workstation", "pci-dss", "hipaa"] } }, "required": ["hardening"] },
    "then": {
      "properties": { "distro": { "pattern": "^(rocky|almalinux)-10\\.[0-9]+$" } },
      "required": ["disk", "users"]
    }
  },
  {
    "if": { "properties": { "kickstart_mode": { "const": "cmdline" } }, "required": ["kickstart_mode"] },
    "then": { "required": ["disk", "users"] }
  }
]
```

Sources: [schema/intent.schema.json](schema/intent.schema.json#L181-L201)

---
## **Validation Workflow in Practice**

### **Step 1: Schema Validation**
The `ansible.utils.validate` module validates the intent against the schema using the **JSON Schema Draft 7** engine. Errors are captured and formatted for user-friendly output.

```yaml
- name: Validate the intent against schema/intent.schema.json
  ansible.utils.validate:
    data: "{{ intent }}"
    criteria: "{{ lookup('ansible.builtin.file', osbuild_intent_schema) | from_json }}"
    engine: ansible.utils.jsonschema
  register: _osbuild_intent_validation
  ignore_errors: true
  no_log: true
```

Sources: [roles/osbuild/tasks/intent.yml](roles/osbuild/tasks/intent.yml#L15-L22)

---
### **Step 2: Error Reporting**
If validation fails, the playbook **fails immediately** with a list of offending fields and their errors:

```yaml
- name: Fail naming the offending intent fields
  ansible.builtin.fail:
    msg: |-
      The intent does not match schema/intent.schema.json:
      {% for e in _osbuild_intent_validation.errors | default([]) %}
        - intent.{{ e.data_path | default('', true) or '(top level)' }}: {{ e.message }}
      {% endfor %}
  when: _osbuild_intent_validation is failed
```

**Example Error Output**:
```
The intent does not match schema/intent.schema.json:
  - intent.disk.size_gib: 10 is less than the minimum of 32
  - intent.hardening: 'stig' is not one of ['none', 'cis-l2-workstation', 'pci-dss', 'hipaa']
  - intent.colour: 'red' was unexpected
```

Sources: [roles/osbuild/tasks/intent.yml](roles/osbuild/tasks/intent.yml#L24-L32), [tests/test_intent.py](tests/test_intent.py#L40-L50)

---
### **Step 3: Runtime Assertions**
After schema validation, the playbook performs **additional checks**:
1. **Component Existence**: Verifies that every component in `intent.components` has a corresponding YAML file in `roles/osbuild/files/<distro>/<major>/<arch>/components/`.
2. **Hardened Build Requirements**: Ensures `disk` and `users` are defined for hardened builds.
3. **First User UID**: Requires the first user to have `uid: 1000` (or default to 1000) for deterministic Ansible resolution.

```yaml
- name: Assert the selected components exist for the target
  ansible.builtin.assert:
    that: lookup('ansible.builtin.fileglob', _dir ~ '/' ~ item ~ '.yml') | length > 0
    fail_msg: >-
      intent.components: '{{ item }}' has no component file for {{ intent.distro }}
      (roles/osbuild/files/{{ osbuild_components_dir }}/{{ item }}.yml).
  loop: "{{ osbuild_blueprint_components }}"
```

Sources: [roles/osbuild/tasks/intent.yml](roles/osbuild/tasks/intent.yml#L70-L120)

---
## **Example Valid Intents**

### **Minimal Fedora Workstation (No Hardening)**
```yaml
intent:
  version: 1
  name: fedora-44-workstation
  description: Fedora Workstation 44
  distro: fedora-44
  arch: x86_64
  hostname: workstation
  components:
    - base
    - gnome-desktop
  hardening: none
  disk:
    size_gib: 476
    encrypt: false
    tmp: tmpfs
  users:
    - name: syncopated
      gecos: Syncopated Admin
  locale:
    language: en_US.UTF-8
    keyboard: us
    timezone: America/New_York
  remote_logging:
    enabled: false
```

Sources: [profiles/examples/fedora-44-workstation.yml](profiles/examples/fedora-44-workstation.yml#L1-L46)

---
### **Hardened Rocky Linux Workstation (CIS L2)**
```yaml
intent:
  version: 1
  name: rocky-10-2-workstation-openscap-cis-l2-workstation
  description: Rocky Linux Workstation 10.2 (OpenSCAP cis-l2-workstation)
  distro: rocky-10.2
  arch: x86_64
  hostname: syncopated-dx
  components:
    - base
    - gnome-desktop
    - openscap-cis-l2-workstation  # Auto-added by hardening profile
  hardening: cis-l2-workstation
  disk:
    size_gib: 476
    encrypt: false
    tmp: tmpfs
  users:
    - name: syncopated
      gecos: Syncopated Admin
      uid: 1000  # Required for deterministic resolution
  locale:
    language: en_US.UTF-8
    keyboard: us
    timezone: America/New_York
```

Sources: [profiles/examples/rocky-10-2-workstation-openscap-cis-l2-workstation.yml](profiles/examples/rocky-10-2-workstation-openscap-cis-l2-workstation.yml#L1-L47)

---
## **Common Validation Errors and Fixes**

| Error | Cause | Fix |
|-------|-------|-----|
| `intent.disk.size_gib: 10 is less than the minimum of 32` | Disk size too small | Set `disk.size_gib` to at least `32`. |
| `intent.hardening: 'stig' is not one of [...]` | Invalid hardening profile | Use `none`, `cis-l2-workstation`, `pci-dss`, or `hipaa`. |
| `intent.components.0: 'openscap-cis' is not valid` | Component name starts with `openscap-` | Remove `openscap-` prefix; it is auto-added for hardened builds. |
| `intent.users.0.name: 'root' is not allowed` | Reserved username | Use a non-reserved name (e.g., `syncopated`). |
| `intent.distro: 'fedora-44' does not match hardening requirements` | Hardening requires EL 10 | Use `rocky-10.2` or `almalinux-10.2` for hardened builds. |
| `intent.remote_logging: missing required fields` | `enabled: true` but missing certs | Provide `url`, `ca_cert`, `client_cert`, and `client_key`. |

Sources: [tests/test_intent.py](tests/test_intent.py#L52-L80)

---
## **Testing Validation Locally**

### **Method 1: Direct Schema Validation**
Use Python's `jsonschema` library to validate an intent:
```python
import jsonschema
import json

schema = json.loads(open("schema/intent.schema.json").read())
intent = {"intent": {...}}  # Your intent here
jsonschema.Draft7Validator(schema).validate(intent["intent"])
```

Sources: [tests/intent_helpers.py](tests/intent_helpers.py#L1-L15)

---
### **Method 2: Ansible Playbook Validation**
Run the build playbook with a test intent:
```bash
ansible-playbook playbooks/build.yml -e @profiles/examples/fedora-44-workstation.yml
```
If validation fails, the playbook will **exit early** with a list of errors.

Sources: [playbooks/build.yml](playbooks/build.yml#L20-L25)

---
### **Method 3: Test Suite Validation**
The test suite (`tests/test_intent.py`) validates all example intents and tests edge cases:
```bash
pytest tests/test_intent.py::test_example_intents_validate -v
```

Sources: [tests/test_intent.py](tests/test_intent.py#L30-L35)

---
## **Key Takeaways**
1. **Validation is the first step** in the build pipeline and **fails fast** with clear error messages.
2. **Schema enforces**:
   - Required fields (`name`, `distro`, `arch`, `hostname`, `components`, `hardening`, `locale`).
   - Field constraints (patterns, enums, min/max values).
   - Conditional requirements (hardened builds need `disk` and `users`).
3. **Runtime assertions** verify:
   - Component file existence.
   - Hardened build requirements.
   - First user UID (`1000`).
4. **Test your intent** using the schema directly, the playbook, or the test suite.

---
## **Next Steps**
- Learn how to **generate blueprints and build scripts** from validated intents: [Running Test Suites](6-running-test-suites)
- Explore the **intent schema in depth**: [Intent Schema and Validation Rules](8-intent-schema-and-validation-rules)
- Understand **component-based composition**: [Component-Based Blueprint Composition](9-component-based-blueprint-composition)