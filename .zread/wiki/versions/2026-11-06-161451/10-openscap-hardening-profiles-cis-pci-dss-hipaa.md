This page documents the **OpenSCAP hardening profiles** implementation in the OSBuild Image Builder, covering **CIS Level 2 Workstation**, **PCI-DSS v4.0.1**, and **HIPAA** compliance frameworks. It explains the architectural integration, profile-specific configurations, tailoring mechanisms, and operational considerations for building hardened system images.

---

## **Architecture Overview**

The OpenSCAP hardening system integrates with OSBuild through a **three-layer compliance stack**:

1. **Profile Selection Layer**: Intent-based hardening profile selection (`cis-l2-workstation`, `pci-dss`, `hipaa`)
2. **Component Layer**: Profile-specific component files defining packages, services, and OpenSCAP configurations
3. **Tailoring Layer**: Runtime customization of OpenSCAP rules and variables through JSON tailoring

```mermaid
graph TD
    A[Intent: hardening] -->|Selects| B[Profile: cis-l2-workstation/pci-dss/hipaa]
    B -->|Loads| C[Component File: openscap-*.yml]
    C -->|Defines| D[Packages, Services, Kernel Args]
    C -->|Specifies| E[OpenSCAP Fragment: profile_id + datastream]
    C -->|Declares| F[Unselected Rules: openscap_unselected]
    D -->|Merges into| G[Blueprint]
    E -->|Generates| H[OpenSCAP Tailoring JSON]
    F -->|Populates| H
    H -->|Consumed by| I[image-builder autotailor]
    I -->|Produces| J[Remediated System Image]
    J -->|Validated by| K[syncopated-scan.sh]
```

**Core Integration Points**:
- **Hardening Task**: `roles/osbuild/tasks/hardening.yml` orchestrates profile validation, tailoring generation, and audit policy configuration
- **Component Files**: Profile-specific YAML files in `roles/osbuild/files/<distro>/<version>/<arch>/components/`
- **Tailoring Template**: `roles/osbuild/templates/openscap-tailoring.json.j2` generates ComplianceAsCode-compatible JSON
- **Audit Configuration**: `roles/osbuild/templates/auditd.conf.j2` implements workstation-optimized audit logging

Sources: [roles/osbuild/tasks/hardening.yml#L1-L50](roles/osbuild/tasks/hardening.yml#L1-L50)

---

## **Profile Comparison**

The three supported hardening profiles target different compliance requirements with distinct rule sets and operational characteristics:

| **Feature** | **CIS Level 2 Workstation** | **PCI-DSS v4.0.1** | **HIPAA** |
|-------------|----------------------------|-------------------|------------|
| **Profile ID** | `xccdf_org.ssgproject.content_profile_cis_workstation_l2` | `xccdf_org.ssgproject.content_profile_pci-dss` | `xccdf_org.ssgproject.content_profile_hipaa` |
| **Data Stream** | `ssg-almalinux10-ds.xml` / `ssg-rhel10-ds.xml` | `ssg-almalinux10-ds.xml` / `ssg-rhel10-ds.xml` | `ssg-almalinux10-ds.xml` / `ssg-rhel10-ds.xml` |
| **Audit Volume Size** | 4 GiB | 4 GiB | 10 GiB |
| **Max Log File** | 32 MB | 32 MB | 64 MB |
| **Number of Logs** | 16 | 16 | 32 |
| **Noise Filter** | Yes (DAC modification, file deletion, unsuccessful access) | Yes (DAC modification, file deletion) | No (all audit rules retained) |
| **Remote Logging** | Optional (journal-upload disabled by default) | Optional | Optional |
| **Encryption Requirement** | Optional | Optional | **Required** (LUKS) |
| **Primary Services** | auditd, crond, firewalld, systemd-journald | auditd, firewalld | auditd, crond, rsyslog |
| **Key Packages** | aide, sudo, libpwquality, sequoia-sq | aide, sudo, cryptsetup, nftables, sequoia-sq | rsyslog, cronie, postfix |

Sources: [roles/osbuild/defaults/main.yml#L541-L547](roles/osbuild/defaults/main.yml#L541-L547), [roles/osbuild/files/almalinux/10/x86_64/components/openscap-cis-l2-workstation.yml](roles/osbuild/files/almalinux/10/x86_64/components/openscap-cis-l2-workstation.yml), [roles/osbuild/files/almalinux/10/x86_64/components/openscap-pci-dss.yml](roles/osbuild/files/almalinux/10/x86_64/components/openscap-pci-dss.yml), [roles/osbuild/files/almalinux/10/x86_64/components/openscap-hipaa.yml](roles/osbuild/files/almalinux/10/x86_64/components/openscap-hipaa.yml)

---

## **Component File Structure**

Each OpenSCAP profile is defined by a **component file** that specifies the compliance configuration:

### **Common Fields Across All Profiles**
```yaml
# Metadata
label: "Human-readable profile name"
repo_urls: []  # Additional repositories (empty for standard profiles)
fragment: "openscap-{profile}.toml"  # TOML fragment for blueprint

# System configuration
services: ["auditd", "crond", ...]  # Enabled systemd services
kernel_args: ["audit_backlog_limit=8192", "audit=1"]  # Kernel parameters

# Package requirements
packages:
  - "audit"
  - "audispd-plugins"
  - "aide"  # File integrity monitoring
  # ... profile-specific packages

# OpenSCAP customization
openscap_unselected:
  - "auditd_data_retention_max_log_file_action"
  - "auditd_data_retention_space_left_action"
  # ... profile-specific rule exclusions
```

### **Profile-Specific Variations**

| **Component** | **CIS L2 Workstation** | **PCI-DSS** | **HIPAA** |
|---------------|------------------------|-------------|------------|
| **Services** | auditd, crond, firewalld, systemd-journald | auditd, firewalld | auditd, crond, rsyslog |
| **Unique Packages** | libpwquality, sudo | cryptsetup, nftables, logrotate | postfix |
| **Unselected Rules** | 47 rules (DAC modification, file deletion, unsuccessful access) | 41 rules (DAC modification, file deletion) | 10 rules (retention actions only) |

**Rationale for Rule Unselection**:
- **CIS/PCI-DSS**: Desktop noise reduction (DAC modification, file deletion, unsuccessful access rules generate excessive events in desktop environments)
- **All Profiles**: Audit retention rules conflict with workstation-optimized rotation policy (fixed cap, no system halts)
- **HIPAA**: Retains all audit rules except retention actions to maintain comprehensive logging

Sources: [roles/osbuild/files/almalinux/10/x86_64/components/openscap-cis-l2-workstation.yml#L25-L80](roles/osbuild/files/almalinux/10/x86_64/components/openscap-cis-l2-workstation.yml#L25-L80), [roles/osbuild/files/almalinux/10/x86_64/components/openscap-pci-dss.yml#L25-L71](roles/osbuild/files/almalinux/10/x86_64/components/openscap-pci-dss.yml#L25-L71), [roles/osbuild/files/almalinux/10/x86_64/components/openscap-hipaa.yml#L25-L43](roles/osbuild/files/almalinux/10/x86_64/components/openscap-hipaa.yml#L25-L43)

---

## **TOML Fragment Structure**

Each profile includes a TOML fragment that defines the OpenSCAP configuration for image-builder:

```toml
# Remediation runs at image build time (org.osbuild.oscap.remediation in the
# "os" pipeline); scap-security-guide and openscap-scanner are added by
# image-builder. Profile: <profile description>.
[customizations.openscap]
profile_id = "xccdf_org.ssgproject.content_profile_<profile_name>"
datastream = "/usr/share/xml/scap/ssg/content/ssg-<distro><version>-ds.xml"
```

**Profile-Specific Fragments**:

| **Profile** | **profile_id** | **datastream** |
|-------------|----------------|----------------|
| CIS L2 Workstation | `xccdf_org.ssgproject.content_profile_cis_workstation_l2` | `ssg-almalinux10-ds.xml` / `ssg-rhel10-ds.xml` |
| PCI-DSS | `xccdf_org.ssgproject.content_profile_pci-dss` | `ssg-almalinux10-ds.xml` / `ssg-rhel10-ds.xml` |
| HIPAA | `xccdf_org.ssgproject.content_profile_hipaa` | `ssg-almalinux10-ds.xml` / `ssg-rhel10-ds.xml` |

Sources: [roles/osbuild/files/almalinux/10/x86_64/components/openscap-cis-l2-workstation.toml](roles/osbuild/files/almalinux/10/x86_64/components/openscap-cis-l2-workstation.toml), [roles/osbuild/files/almalinux/10/x86_64/components/openscap-pci-dss.toml](roles/osbuild/files/almalinux/10/x86_64/components/openscap-pci-dss.toml), [roles/osbuild/files/almalinux/10/x86_64/components/openscap-hipaa.toml](roles/osbuild/files/almalinux/10/x86_64/components/openscap-hipaa.toml)

---

## **Tailoring Mechanism**

The **OpenSCAP tailoring** system allows runtime customization of compliance profiles through JSON configuration:

### **Tailoring Generation Process**

1. **Rule Unselection**: Profile-specific `openscap_unselected` rules are marked as `evaluate: false`
2. **Variable Overrides**: Custom variables (e.g., `var_password_pam_minlen`) are injected
3. **JSON Output**: Template generates ComplianceAsCode-compatible JSON for `autotailor`

```json
{
  "profiles": [{
    "id": "<profile_name>_syncopated",
    "base_profile_id": "<original_profile_name>",
    "rules": {
      "<rule_id>": {"evaluate": false},
      ...
    },
    "variables": {
      "<variable_name>": {"value": "<value>"}
    }
  }]
}
```

### **Variable Constraints**

| **Variable** | **Supported Profiles** | **Purpose** |
|--------------|------------------------|-------------|
| `var_password_pam_minlen` | CIS L2 Workstation, PCI-DSS | Minimum password length |
| Other variables | All profiles | Profile-specific customizations |

**Validation Rule**:
```yaml
# From roles/osbuild/tasks/hardening.yml
- name: Assert the OpenSCAP variables apply to the hardening profile
  ansible.builtin.assert:
    that:
      - osbuild_openscap_variables is mapping
      - osbuild_openscap_variables | length == 0 or osbuild_hardening != 'none'
      - 'var_password_pam_minlen' not in osbuild_openscap_variables
        or osbuild_hardening in ['cis-l2-workstation', 'pci-dss']
```

Sources: [roles/osbuild/tasks/hardening.yml#L40-L52](roles/osbuild/tasks/hardening.yml#L40-L52), [roles/osbuild/templates/openscap-tailoring.json.j2](roles/osbuild/templates/openscap-tailoring.json.j2)

---

## **Audit Policy Configuration**

The hardening system implements a **workstation-optimized audit policy** that balances compliance with usability:

### **Audit Daemon Configuration (`auditd.conf`)**

```ini
# Log rotation within fixed cap
max_log_file = 32  # MB (64 for HIPAA)
num_logs = 16      # (32 for HIPAA)
max_log_file_action = rotate
space_left = 25%
space_left_action = exec /usr/local/sbin/syncopated-audit-warn
admin_space_left = 10%
admin_space_left_action = rotate
disk_full_action = rotate
disk_error_action = syslog
```

### **Volume Sizing**

| **Profile** | **Volume Size** | **Total Audit Log Capacity** |
|-------------|-----------------|-------------------------------|
| CIS L2 Workstation | 4 GiB | 32 MB × 16 = 512 MB |
| PCI-DSS | 4 GiB | 32 MB × 16 = 512 MB |
| HIPAA | 10 GiB | 64 MB × 32 = 2 GB |

### **Audit Warning System**

When audit volume free space drops below **25%**, the system triggers:
1. **Journal Warning**: Logs warning message to systemd journal
2. **MOTD Warning**: Updates `/etc/motd` with audit space warning
3. **Cockpit Banner**: Displays warning in Cockpit web interface (if installed)
4. **GNOME Notification**: Shows desktop notification via `syncopated-audit-notify`

**Components**:
- `syncopated-audit-warn`: Shell script that checks space and generates warnings
- `syncopated-audit-notify`: Desktop notification script
- `syncopated-audit-check.service`: Systemd service for space checking
- `syncopated-audit-check.timer`: Hourly systemd timer

Sources: [roles/osbuild/templates/auditd.conf.j2](roles/osbuild/templates/auditd.conf.j2), [roles/osbuild/tasks/hardening.yml#L80-L140](roles/osbuild/tasks/hardening.yml#L80-L140)

---

## **Remote Logging Integration**

OpenSCAP-hardened builds support **optional remote logging** via `systemd-journal-upload` with mTLS authentication:

### **Configuration Flow**

```mermaid
sequenceDiagram
    participant Intent as Build Intent
    participant Hardening as tasks/hardening.yml
    participant Blueprint as Blueprint Generation
    participant Image as Built Image

    Intent->>Hardening: remote_logging.enabled=true
    Intent->>Hardening: url, ca_cert, client_cert, client_key
    Hardening->>Hardening: Validate certificates (PEM format)
    Hardening->>Blueprint: Add systemd-journal-remote package
    Hardening->>Blueprint: Enable systemd-journal-upload service
    Hardening->>Blueprint: Configure mTLS certificates
    Hardening->>Blueprint: Create journal-upload.conf.d drop-ins
    Blueprint->>Image: Include remote logging configuration
    Image->>Image: systemd-journal-upload ships logs to remote
```

### **Certificate Requirements**

- **Format**: PEM-encoded X.509 certificates and private keys
- **Sources**: Can be provided as:
  - Direct PEM text in intent
  - File paths on controller (read at build time)
- **Validation**: Must contain `-----BEGIN` header

### **Service Configuration**

**Enabled Services**:
- `systemd-journal-upload`: Journal upload service
- `systemd-journald-audit.socket`: Audit socket for journald

**Configuration Files**:
- `/etc/systemd/journal-upload.conf.d/50-syncopated.conf`: Upload configuration
- `/etc/systemd/system/systemd-journal-upload.service.d/50-syncopated.conf`: Service overrides
- `/etc/pki/syncopated/journal-upload/`: Certificate directory (mode 0700)

### **CIS-Specific Behavior**

When remote logging is **disabled** for CIS L2 Workstation:
- The `service_systemd-journal-upload_enabled` rule is **unselected** in the OpenSCAP tailoring
- This prevents the rule from appearing as "failed" in compliance scans

Sources: [roles/osbuild/tasks/hardening.yml#L200-L244](roles/osbuild/tasks/hardening.yml#L200-L244)

---

## **Usage Examples**

### **Building a CIS L2 Workstation Image**

```yaml
# profiles/examples/rocky-10-2-workstation-openscap-cis-l2-workstation.yml
intent:
  version: 1
  name: rocky-10-2-workstation-cis-l2
  description: Rocky Linux 10.2 CIS L2 Workstation
  distro: rocky-10.2
  arch: x86_64
  components:
    - base
    - gnome-desktop
    - desktop
    # ... other components
  hardening: cis-l2-workstation  # Selects openscap-cis-l2-workstation component
  disk:
    size_gib: 476
    encrypt: false
  remote_logging:
    enabled: false
```

**Build Command**:
```bash
ansible-playbook playbooks/build.yml \
  -e @profiles/examples/rocky-10-2-workstation-openscap-cis-l2-workstation.yml
```

### **Building a HIPAA-Compliant Image with Encryption**

```yaml
# profiles/examples/rocky-10-2-workstation-openscap-hipaa.yml
intent:
  version: 1
  name: rocky-10-2-workstation-hipaa
  description: Rocky Linux 10.2 HIPAA Workstation
  distro: rocky-10.2
  arch: x86_64
  components:
    - base
    - gnome-desktop
    # ... other components
  hardening: hipaa  # Selects openscap-hipaa component
  disk:
    size_gib: 476
    encrypt: true  # Required for HIPAA
  remote_logging:
    enabled: false
```

### **Building with Custom OpenSCAP Variables**

```yaml
intent:
  # ... standard configuration
  hardening: cis-l2-workstation
  osbuild_openscap_variables:
    var_password_pam_minlen: "12"  # Require 12-character passwords
```

Sources: [profiles/examples/rocky-10-2-workstation-openscap-cis-l2-workstation.yml](profiles/examples/rocky-10-2-workstation-openscap-cis-l2-workstation.yml), [profiles/examples/rocky-10-2-workstation-openscap-hipaa.yml](profiles/examples/rocky-10-2-workstation-openscap-hipaa.yml), [profiles/examples/rocky-10-2-workstation-openscap-pci-dss.yml](profiles/examples/rocky-10-2-workstation-openscap-pci-dss.yml)

---

## **Validation and Testing**

### **Compliance Scan Workflow**

The `syncopated-scan.sh` script performs **stock and tailored compliance scans**:

```mermaid
flowchart TD
    A[Start Scan] --> B[Read Configuration]
    B --> C[Validate Data Stream]
    C --> D[Run Stock Scan]
    D --> E[Generate Tailoring]
    E --> F[Run Tailored Scan]
    F --> G[Generate Reports]
    G --> H[Output Results]

    subgraph Reports
    H --> H1[stock-arf.xml]
    H --> H2[stock-report.html]
    H --> H3[tailored-arf.xml]
    H --> H4[tailored-report.html]
    H --> H5[tailoring.xml]
    H --> H6[summary.txt]
    end
```

**Configuration File** (`/etc/sysconfig/syncopated-scan`):
```ini
DATASTREAM=/usr/share/xml/scap/ssg/content/ssg-rhel10-ds.xml
PROFILE=xccdf_org.ssgproject.content_profile_cis_workstation_l2
TAILORING_FILES="/usr/share/xml/osbuild-openscap-data/tailoring.xml /oscap_data/tailoring.xml"
TAILORING_JSON=/etc/syncopated/openscap-tailoring.json
```

### **Test Coverage**

The `test_openscap_tailoring.py` test suite validates:
1. **Rule Existence**: All unselected rules exist in the SCAP data stream
2. **Tailoring Completeness**: All retention/halt rules are properly unselected
3. **Scan Functionality**: Tailored scans report unselected rules as "notselected"
4. **Profile Consistency**: HIPAA retains all audit rules except retention actions

**Test Matrix**:
| **Test** | **CIS L2** | **PCI-DSS** | **HIPAA** |
|----------|------------|-------------|-----------|
| Rule existence validation | ✅ | ✅ | ✅ |
| Retention rule unselection | ✅ | ✅ | ✅ |
| DAC modification rule unselection | ✅ | ✅ | ❌ (retained) |
| File deletion rule unselection | ✅ | ✅ | ❌ (retained) |
| Scan integration test | ✅ | ✅ | ✅ |

Sources: [tests/test_openscap_tailoring.py](tests/test_openscap_tailoring.py)

---
## **Implementation Details**

### **Hardening Task Workflow**

The `tasks/hardening.yml` playbook executes the following workflow:

```mermaid
flowchart TD
    A[Start] --> B[Validate hardening profile]
    B --> C[Validate component selection]
    C --> D[Initialize facts]
    D --> E{hardening != none?}
    E -->|Yes| F[Prepare audit policy]
    E -->|No| G[Skip hardening]
    F --> H[Load profile configuration]
    H --> I[Extract profile metadata]
    I --> J[Unselect journal-upload rule if remote logging off]
    J --> K[Generate OpenSCAP tailoring JSON]
    K --> L[Configure audit warning system]
    L --> M[Configure audit files and services]
    M --> N[Add Cockpit banner if installed]
    N --> O{remote_logging.enabled?}
    O -->|Yes| P[Configure remote logging]
    O -->|No| Q[Disable journal-upload service]
    P --> R[Validate certificates]
    R --> S[Create PKI directory]
    S --> T[Generate remote logging config files]
    T --> U[End]
    Q --> U
    G --> U
```

### **Profile Selection Validation**

The system enforces **one-to-one mapping** between hardening profile and OpenSCAP component:

```yaml
# From tasks/hardening.yml
- name: Assert the selected openscap-* component matches the hardening profile
  ansible.builtin.assert:
    that: >-
      osbuild_blueprint_components | select('match', '^openscap-') | list
      == ([] if osbuild_hardening == 'none' else ['openscap-' ~ osbuild_hardening])
    fail_msg: >-
      hardening '{{ osbuild_hardening }}' needs exactly the component
      {{ 'none' if osbuild_hardening == 'none' else 'openscap-' ~ osbuild_hardening }};
      selected: {{ osbuild_blueprint_components | select('match', '^openscap-') | join(', ') or 'none' }}.
      Set the hardening profile, not the component.
```

### **Cross-Distribution Support**

The OpenSCAP profiles are available for:
- **AlmaLinux 10** (x86_64)
- **Rocky Linux 10** (x86_64)
- **Fedora** (via RHEL-compatible data streams)

**Component File Locations**:
```
roles/osbuild/files/
├── almalinux/
│   └── 10/
│       └── x86_64/
│           └── components/
│               ├── openscap-cis-l2-workstation.yml
│               ├── openscap-hipaa.yml
│               └── openscap-pci-dss.yml
└── rocky/
    └── 10/
        └── x86_64/
            └── components/
                ├── openscap-cis-l2-workstation.yml
                ├── openscap-hipaa.yml
                └── openscap-pci-dss.yml
```

Sources: [roles/osbuild/tasks/hardening.yml#L10-L25](roles/osbuild/tasks/hardening.yml#L10-L25)

---
## **Best Practices**

### **Profile Selection Guidelines**

| **Use Case** | **Recommended Profile** | **Rationale** |
|--------------|-------------------------|---------------|
| General-purpose workstation with security requirements | CIS L2 Workstation | Balanced security with desktop usability |
| Payment card processing systems | PCI-DSS | Payment Card Industry compliance |
| Healthcare data handling | HIPAA | Health Insurance Portability and Accountability Act compliance |
| Development/testing environments | None | No hardening overhead |
| Systems with strict audit requirements | HIPAA | Most comprehensive audit rule retention |

### **Performance Considerations**

1. **Audit Log Volume**:
   - CIS/PCI-DSS: 4 GiB volume supports ~512 MB of audit logs (32 MB × 16)
   - HIPAA: 10 GiB volume supports ~2 GB of audit logs (64 MB × 32)
   - **Recommendation**: Monitor `/var/log/audit` usage; adjust `max_log_file` and `num_logs` based on event rate

2. **Desktop Noise Filtering**:
   - CIS/PCI-DSS: Filters DAC modification, file deletion, and unsuccessful access events
   - **Impact**: Reduces audit log volume by ~95% in desktop environments
   - **Trade-off**: Some security-relevant events may be filtered

3. **Remote Logging**:
   - **Overhead**: Minimal CPU/memory impact; network bandwidth depends on event rate
   - **Recommendation**: Enable for centralized compliance monitoring

### **Customization Recommendations**

1. **Password Policy**:
   - Set `var_password_pam_minlen` in `osbuild_openscap_variables` for CIS/PCI-DSS
   - Example: `var_password_pam_minlen: "12"` for 12-character minimum

2. **Disk Encryption**:
   - **HIPAA**: Always enable (`disk.encrypt: true`)
   - **CIS/PCI-DSS**: Recommended but optional

3. **Remote Logging**:
   - Configure with proper mTLS certificates for secure log transmission
   - Test connectivity before production deployment

---
## **Troubleshooting**

### **Common Issues and Solutions**

| **Issue** | **Root Cause** | **Solution** |
|-----------|----------------|--------------|
| Build fails with "hardening must be none or one of..." | Invalid hardening profile name | Use `cis-l2-workstation`, `pci-dss`, `hipaa`, or `none` |
| Build fails with "hardening needs exactly the component..." | Manual component selection | Remove `openscap-*` from `components`; use `hardening` only |
| OpenSCAP scan reports rules as "failed" | Missing tailoring or incorrect profile | Verify `osbuild_hardening` matches intent; check tailoring JSON |
| Audit logs filling disk | Insufficient volume size | Increase `disk.size_gib` or adjust audit policy |
| Desktop notifications not showing | Missing GNOME session | Install `gnome-desktop` component; verify user session |
| Remote logging not working | Certificate or configuration error | Validate PEM format; check `journal-upload.conf` |

### **Debugging Commands**

**Verify OpenSCAP Profile**:
```bash
oscap xccdf eval --profile xccdf_org.ssgproject.content_profile_cis_workstation_l2 \
  /usr/share/xml/scap/ssg/content/ssg-rhel10-ds.xml
```

**Check Audit Log Status**:
```bash
auditctl -s
ls -lh /var/log/audit/
```

**Test Remote Logging**:
```bash
journalctl -u systemd-journal-upload -f
```

**Validate Tailoring JSON**:
```bash
python3 -m json.tool /etc/syncopated/openscap-tailoring.json
```

---
## **Next Steps**

- **For building hardened images**: See [Essential Justfile Recipes](3-essential-justfile-recipes) for automated build workflows
- **For understanding the component system**: See [Component-Based Blueprint Composition](9-component-based-blueprint-composition)
- **For validating builds**: See [Validating Intents Against Schema](5-validating-intents-against-schema)
- **For testing compliance**: See [Testing Strategy (BATS, RSpec, Cucumber, pytest)](22-testing-strategy-bats-rspec-cucumber-pytest)