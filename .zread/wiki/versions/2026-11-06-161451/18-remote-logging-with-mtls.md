This page documents the architecture, configuration, and operational behavior of the **Remote Logging with mTLS** feature in the Syncopated OSBuild system. The feature enables secure, mutually authenticated journal forwarding from workstations to a centralized log host using `systemd-journal-upload` over HTTPS with mTLS.

---

## Architecture Overview
The remote logging system follows a **client-server mTLS pattern** with the following components:

```mermaid
graph TD
    A[Workstation\n(journald + auditd)] -->|journal entries| B[systemd-journal-upload\n(client)]
    B -->|mTLS/HTTPS| C[systemd-journal-remote\n(server)]
    C --> D[Central Log Storage]

    subgraph Workstation
        A
        B
        E[/etc/pki/syncopated/journal-upload/\n(CA, client cert, client key)]
        F[/etc/systemd/journal-upload.conf.d/50-syncopated.conf]
        G[/etc/systemd/system/systemd-journal-upload.service.d/50-syncopated.conf]
    end

    subgraph Log Host
        C
        H[/etc/pki/syncopated/journal-remote/\n(CA, server cert, server key)]
    end

    style A fill:#f9f,stroke:#333
    style B fill:#bbf,stroke:#333
    style C fill:#bbf,stroke:#333
    style D fill:#9f9,stroke:#333
```

**Key Architectural Principles**:
- **Mutual TLS (mTLS)**: Both client (workstation) and server (log host) authenticate each other using X.509 certificates signed by a shared CA.
- **Non-blocking**: Workstation operations are **never dependent** on log host availability. If the log host is unreachable, the uploader retries every 30 seconds indefinitely, while journald retains all entries locally.
- **Audit Integration**: Audit events (via `systemd-journald-audit.socket`) are automatically included in the forwarded journal stream.
- **Security Hardening**: Certificates and keys are stored with restrictive permissions (`0600` for files, `0700` for directories) and injected into the service via `LoadCredential` to avoid filesystem access.

Sources: [roles/osbuild/tasks/hardening.yml#L18-L24](roles/osbuild/tasks/hardening.yml#L18-L24), [roles/osbuild/templates/systemd/journal-upload-service.conf.j2](roles/osbuild/templates/systemd/journal-upload-service.conf.j2)

---

## Configuration Schema
The `remote_logging` block in the **intent schema** defines the required parameters:

| Parameter    | Type      | Required | Description                                                                                     | Example Value                          |
|--------------|-----------|----------|-------------------------------------------------------------------------------------------------|----------------------------------------|
| `enabled`    | boolean   | Yes      | Enable/disable remote logging.                                                                 | `true`                                 |
| `url`        | string    | Yes*     | HTTPS endpoint of the log host.                                                                | `https://logs.example.net:19532`       |
| `ca_cert`    | string    | Yes*     | PEM-encoded CA certificate (or path to file on controller).                                    | `-----BEGIN CERTIFICATE-----...`       |
| `client_cert`| string    | Yes*     | PEM-encoded client certificate (or path to file on controller).                               | `-----BEGIN CERTIFICATE-----...`       |
| `client_key` | string    | Yes*     | PEM-encoded client private key (or path to file on controller).                               | `-----BEGIN PRIVATE KEY-----...`       |

\* Required when `enabled: true`.

**Validation Rules**:
- `url` must match the pattern `^https://[^/\s"]+(/[^\s"]*)?$`.
- All certificate/key fields must be non-empty and contain valid PEM data (detected by the presence of `-----BEGIN` headers).
- If `enabled: false` (default), the `systemd-journal-upload` service is **disabled**, and the CIS hardening rule `service_systemd-journal-upload_enabled` is **unselected** (for `cis-l2-workstation` profiles).

Sources: [schema/intent.schema.json#L140-L155](schema/intent.schema.json#L140-L155), [roles/osbuild/tasks/hardening.yml#L195-L205](roles/osbuild/tasks/hardening.yml#L195-L205)

---

## Implementation Details

### 1. Certificate and Key Handling
Certificates and keys can be provided in two ways:
1. **Direct PEM text** in the intent file.
2. **File paths** on the Ansible controller (read at playbook runtime).

The system:
- Validates that all PEM data contains `-----BEGIN` headers.
- Embeds the PEM content into the blueprint (with `0600` permissions).
- Stores them in `/etc/pki/syncopated/journal-upload/` on the workstation.

**Security Note**: The private key is **never logged** or exposed in the build script. All files containing credentials are set to mode `0600`.

Sources: [roles/osbuild/tasks/hardening.yml#L207-L220](roles/osbuild/tasks/hardening.yml#L207-L220), [tests/test_intent.py#L549-L582](tests/test_intent.py#L549-L582)

---

### 2. Service Configuration
The feature generates two **systemd drop-in files**:

#### `/etc/systemd/journal-upload.conf.d/50-syncopated.conf`
```ini
[Upload]
URL=https://logs.example.net:19532
ServerKeyFile=/run/credentials/systemd-journal-upload.service/client.key
ServerCertificateFile=/run/credentials/systemd-journal-upload.service/client.pem
TrustedCertificateFile=/run/credentials/systemd-journal-upload.service/ca.pem
```
- **Purpose**: Configures the `systemd-journal-upload` service to forward logs to the specified URL using mTLS.
- **Credentials**: Injected via `LoadCredential` (see below) to avoid filesystem access by the dynamically user-run service.

#### `/etc/systemd/system/systemd-journal-upload.service.d/50-syncopated.conf`
```ini
[Unit]
StartLimitIntervalSec=0

[Service]
LoadCredential=client.key:/etc/pki/syncopated/journal-upload/client.key
LoadCredential=client.pem:/etc/pki/syncopated/journal-upload/client.pem
LoadCredential=ca.pem:/etc/pki/syncopated/journal-upload/ca.pem
Restart=always
RestartSec=30s
```
- **Purpose**: Ensures the service:
  - **Never stops retrying** (`StartLimitIntervalSec=0`, `Restart=always`, `RestartSec=30s`).
  - **Loads credentials securely** via `LoadCredential`, which copies the files into a temporary filesystem namespace accessible only to the service.
  - **Fails gracefully**: If the log host is unreachable, the service logs the failure but does not affect workstation operation.

Sources: [roles/osbuild/templates/systemd/journal-upload.conf.j2](roles/osbuild/templates/systemd/journal-upload.conf.j2), [roles/osbuild/templates/systemd/journal-upload-service.conf.j2](roles/osbuild/templates/systemd/journal-upload-service.conf.j2)

---
### 3. Package and Service Management
When `remote_logging.enabled: true`:
- The `systemd-journal-remote` package is added to the blueprint.
- The `systemd-journal-upload` and `systemd-journald-audit.socket` services are **enabled**.
- The `service_systemd-journal-upload_enabled` OpenSCAP rule is **not unselected** (for CIS hardening).

When `remote_logging.enabled: false` (default):
- The `systemd-journal-upload` service is **disabled** (if the package is present).
- The `service_systemd-journal-upload_enabled` OpenSCAP rule is **unselected** (for CIS hardening).

Sources: [roles/osbuild/tasks/hardening.yml#L200-L244](roles/osbuild/tasks/hardening.yml#L200-L244), [tests/test_intent.py#L532-L547](tests/test_intent.py#L532-L547)

---
### 4. Directory and File Permissions
The following directories and files are created with strict permissions:

| Path                                      | Mode   | Owner  | Purpose                                  |
|-------------------------------------------|--------|--------|------------------------------------------|
| `/etc/pki/syncopated/journal-upload/`     | `0700` | root   | PKI directory for certificates/keys.     |
| `/etc/pki/syncopated/journal-upload/ca.pem` | `0600` | root   | CA certificate.                           |
| `/etc/pki/syncopated/journal-upload/client.pem` | `0600` | root | Client certificate.                       |
| `/etc/pki/syncopated/journal-upload/client.key` | `0600` | root | Client private key.                       |
| `/etc/systemd/journal-upload.conf.d/`     | `0755` | root   | Drop-in configuration directory.         |
| `/etc/systemd/system/systemd-journal-upload.service.d/` | `0755` | root | Service override directory.               |

Sources: [roles/osbuild/tasks/hardening.yml#L210-L230](roles/osbuild/tasks/hardening.yml#L210-L230)

---
## End-to-End Testing
The system includes **comprehensive end-to-end tests** that verify:
1. **Journal and audit entries** are successfully forwarded to the log host.
2. **Clients without trusted certificates** are refused by the log host.
3. **The uploader verifies the log host's certificate** (rejects imposters).
4. **Unreachable log hosts** fail fast (within 60 seconds) and only log the error.

**Test Setup**:
- A local `systemd-journal-remote` instance is spawned as the log host.
- A temporary PKI (CA, server cert, client cert) is generated for testing.
- The `systemd-journal-upload` service is run with the generated configuration.

**Test Scenarios**:
| Test Case                                      | Expected Result                                                                 |
|------------------------------------------------|---------------------------------------------------------------------------------|
| Valid mTLS connection                          | Journal and audit entries appear in the log host's journal.                   |
| Client with untrusted certificate              | Connection refused; no entries appear in the log host's journal.               |
| Log host with untrusted certificate            | Connection refused; uploader fails with an error.                              |
| Unreachable log host                           | Uploader fails within 60 seconds; no hanging or blocking.                      |

Sources: [tests/test_journal_remote_e2e.py](tests/test_journal_remote_e2e.py)

---
## Integration with Hardening Profiles
The remote logging feature integrates with OpenSCAP hardening profiles as follows:

| Hardening Profile          | Behavior                                                                                     |
|----------------------------|---------------------------------------------------------------------------------------------|
| `none`                     | Remote logging can be enabled/disabled independently.                                         |
| `cis-l2-workstation`       | If remote logging is **disabled**, the `service_systemd-journal-upload_enabled` rule is unselected. |
| `pci-dss`                  | No special handling (remote logging is optional).                                            |
| `hipaa`                    | No special handling (remote logging is optional).                                            |

**Note**: The `cis-l2-workstation` profile explicitly disables the `systemd-journal-upload` service when remote logging is off, as the CIS benchmark requires this service to be disabled if not in use.

Sources: [roles/osbuild/tasks/hardening.yml#L75-L85](roles/osbuild/tasks/hardening.yml#L75-L85)

---
## Example Intent Configuration
```yaml
intent:
  name: workstation-remote-logging
  distro: rocky-10.2
  arch: x86_64
  hostname: workstation.example.net
  components:
    - workstation-base
    - openscap-cis-l2-workstation
  hardening: cis-l2-workstation
  disk:
    size_gib: 100
    encrypt: true
  users:
    - name: alice
      gecos: Alice Admin
      groups: [wheel]
  locale:
    language: en_US.UTF-8
    keyboard: us
    timezone: America/New_York
  remote_logging:
    enabled: true
    url: https://logs.example.net:19532
    ca_cert: |
      -----BEGIN CERTIFICATE-----
      MIIB... (CA certificate PEM)
      -----END CERTIFICATE-----
    client_cert: |
      -----BEGIN CERTIFICATE-----
      MIIB... (client certificate PEM)
      -----END CERTIFICATE-----
    client_key: |
      -----BEGIN PRIVATE KEY-----
      MIIB... (client private key PEM)
      -----END PRIVATE KEY-----
```

Sources: [schema/intent.schema.json#L140-L155](schema/intent.schema.json#L140-L155)

---
## Troubleshooting
| Issue                                      | Diagnosis                                                                                     | Solution                                                                                     |
|--------------------------------------------|-----------------------------------------------------------------------------------------------|----------------------------------------------------------------------------------------------|
| Uploader fails to start                    | Check `journalctl -u systemd-journal-upload` for errors.                                    | Verify the `URL` in `/etc/systemd/journal-upload.conf.d/50-syncopated.conf` is correct.   |
| Connection refused by log host             | Log host logs show "client certificate verification failed."                                | Ensure the client certificate is signed by the CA trusted by the log host.                  |
| Uploader retries indefinitely              | Expected behavior if the log host is unreachable.                                            | Check network connectivity and log host status. The workstation remains fully operational. |
| Missing audit events in remote logs        | Verify `systemd-journald-audit.socket` is enabled.                                           | Ensure the `auditd` service is running and the socket is active.                            |
| Permission errors on PKI files            | Check `ls -la /etc/pki/syncopated/journal-upload/`.                                          | Ensure all files have mode `0600` and the directory has mode `0700`.                       |

Sources: [tests/test_journal_remote_e2e.py#L200-L226](tests/test_journal_remote_e2e.py#L200-L226)

---
## Next Steps
- To understand how this feature integrates with the broader **Three-Layer Stack Architecture**, see [Architecture: Three-Layer Stack (Base Image, Host, User)](7-architecture-three-layer-stack-base-image-host-user).
- For details on **OpenSCAP hardening profiles**, refer to [OpenSCAP Hardening Profiles (CIS, PCI-DSS, HIPAA)](10-openscap-hardening-profiles-cis-pci-dss-hipaa).
- To explore **build customization**, see [Component-Based Blueprint Composition](9-component-based-blueprint-composition).