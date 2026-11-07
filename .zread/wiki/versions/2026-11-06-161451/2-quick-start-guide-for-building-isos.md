This guide provides a **practical, step-by-step introduction** to building unattended installer ISOs using the OSBuild Image Builder. It assumes no prior knowledge of the system and focuses on the **fastest path to a working ISO** using the provided `just` recipes and example intents.

---

## Prerequisites
Before building, ensure your environment meets these requirements:

| Requirement | Purpose | Verification |
|-------------|---------|--------------|
| `just` | Command runner for recipes | `just --version` |
| Python 3 | Required for dependencies and scripts | `python3 --version` |
| Ruby (matching `.ruby-version`) | Required for Ruby-based tools | `ruby -v` |
| Passwordless sudo on builder host | Required for Ansible tasks | `just check-host` |
| Builder host (`tinybot` by default) | Runs `image-builder` | `just doctor` |
| x86_64 architecture | All targets are x86_64 | `uname -m` |

**Verification Commands**:
```bash
just setup      # Installs .venv, Ansible collections, and Ruby bundle
just doctor     # Lists all external tools (bats, shellcheck, ansible-lint, etc.)
just check-host # Validates SSH, sudo, and image-builder on the builder
```
Sources: [Justfile](Justfile#L200-L250), [README.md](README.md#L60-L80)

---

## Step 1: Understand Intents
An **intent** is a YAML file that defines the **entire configuration** of your ISO: distribution, components, hardening profile, disk layout, users, locale, and remote logging. Intents are validated against the schema before any build begins.

### Key Fields in an Intent
| Field | Description | Example |
|-------|-------------|---------|
| `intent.name` | Unique name for the ISO (used in filenames) | `my-workstation` |
| `intent.distro` | Target distribution (e.g., `fedora-44`, `rocky-10.2`) | `rocky-10.2` |
| `intent.arch` | Architecture (currently only `x86_64`) | `x86_64` |
| `intent.hostname` | Hostname for the installed machine | `my-workstation` |
| `intent.components` | List of component names (e.g., `base`, `gnome-desktop`) | `["base", "gnome-desktop"]` |
| `intent.hardening` | OpenSCAP profile (`none`, `cis-l2-workstation`, `pci-dss`, `hipaa`) | `cis-l2-workstation` |
| `intent.disk.size_gib` | Target disk size in GiB (minimum 32) | `476` (for 512 GB disk) |
| `intent.users` | List of users to create (initial password: `syncopated`) | `[{name: "user", gecos: "User"}]` |
| `intent.locale` | Language, keyboard, and timezone | `{language: "en_US.UTF-8", keyboard: "us", timezone: "America/New_York"}` |

Sources: [schema/intent.schema.json](schema/intent.schema.json#L1-L100), [profiles/examples/rocky-10-2-workstation-openscap-cis-l2-workstation.yml](profiles/examples/rocky-10-2-workstation-openscap-cis-l2-workstation.yml#L1-L47)

---

## Step 2: List Available Intents
The repository includes **pre-configured example intents** for common use cases. List them with:
```bash
just intents
```
This outputs all intents in `profiles/` (local) and `profiles/examples/` (examples), marked accordingly.

**Example Output**:
```
rocky-10-2-workstation-openscap-cis-l2-workstation.yml  example
fedora-44-workstation.yml                              example
almalinux-10-2-workstation.yml                          example
```
Sources: [Justfile](Justfile#L115-L120)

---

## Step 3: Copy and Customize an Intent
1. **Copy the closest example** to `profiles/`:
   ```bash
   cp profiles/examples/fedora-44-workstation.yml profiles/my-workstation.yml
   ```
   Sources: [docs/just-for-dummies.md](docs/just-for-dummies.md#L30-L35)

2. **Edit the intent** to match your requirements. Focus on these fields:
   - `intent.name`: Unique name for your ISO (e.g., `my-workstation`).
   - `intent.hostname`: Hostname for the installed machine.
   - `intent.disk.size_gib`: Target disk size (e.g., `476` for 512 GB).
   - `intent.users`: List of users (initial password: `syncopated`).
   - `intent.locale`: Language, keyboard, and timezone.

   **Example Customization**:
   ```yaml
   intent:
     version: 1
     name: my-workstation
     description: My Custom Workstation
     distro: fedora-44
     arch: x86_64
     hostname: my-workstation
     components:
       - base
       - gnome-desktop
       - development
     hardening: none
     disk:
       size_gib: 476
       encrypt: false
       tmp: tmpfs
     users:
       - name: myuser
         gecos: My User
     locale:
       language: en_US.UTF-8
       keyboard: us
       timezone: America/New_York
     remote_logging:
       enabled: false
   ```
   Sources: [profiles/examples/fedora-44-workstation.yml](profiles/examples/fedora-44-workstation.yml#L1-L46)

---

## Step 4: Validate the Intent
Before building, validate your intent against the schema:
```bash
just validate-intents
```
This checks all intents in `profiles/examples/` and `profiles/` against `schema/intent.schema.json`. If your intent is invalid, the command will **fail with a descriptive error**.

**Example Error**:
```
validate-intents: profiles/my-workstation.yml: 'distro' is a required property
```
Sources: [Justfile](Justfile#L130-L145)

---

## Step 5: Build the ISO
Run the build with:
```bash
just iso my-workstation
```
This:
1. Validates the intent.
2. Generates the blueprint, kickstart, and build script on the builder.
3. Executes the build **inside the play** (no second step required).
4. Outputs the ISO to `/var/tmp/osbuild-images/<name>-<commit>.iso` on the builder.

**What to Expect**:
- The play will **pause** at the task `"Wait for the image-builder job to finish"`. This is normal and can take **up to 4 hours**.
- The terminal will **not show live progress** during the build. Use `just watch` in another terminal for real-time feedback.

Sources: [Justfile](Justfile#L40-L50), [playbooks/build.yml](playbooks/build.yml#L1-L93)

---

## Step 6: Monitor the Build (Optional)
Open a **second terminal** and run:
```bash
just watch
```
This launches the **TUI progress viewer**, which displays:
- Current phase, pipeline, and stage.
- Progress bar and elapsed time.
- Recent log lines.
- Green `FINISHED` banner on success or red `FAILED` banner on failure.

**Example Output**:
```
Builder: tinybot
Phase:   org.osbuild.rpm
Pipeline: build
Stage:   12/42 (28%)
Elapsed: 1h 23m 45s
Status:  Running
```
Press `q` to quit the viewer.

Sources: [Justfile](Justfile#L125-L130), [bin/osbuild-progress](bin/osbuild-progress)

---

## Step 7: Fetch the ISO
After the build completes, copy the ISO to your local machine:
```bash
just fetch my-workstation
```
This downloads all artifacts matching `<name>-*` from the builder to `./dist/`.

**Example Output**:
```
receiving incremental file list
dist/my-workstation-<commit>.iso
dist/my-workstation-<commit>.credentials.txt
```
Sources: [Justfile](Justfile#L110-L115)

---

## Step 8: Use the ISO
The ISO is now ready for use:
- **File Location**: `./dist/my-workstation-<commit>.iso`
- **Credentials**: Initial passwords are in `./dist/my-workstation-<commit>.credentials.txt`.
- **Boot the ISO**: Use a tool like `virt-install`, `qemu`, or burn it to a USB drive.

**Example `virt-install` Command**:
```bash
virt-install \
  --name my-workstation \
  --memory 8192 \
  --vcpus 4 \
  --disk size=50 \
  --cdrom ./dist/my-workstation-<commit>.iso \
  --os-type linux \
  --os-variant fedora44
```

---
## Architecture Overview
The build process follows this **high-level flow**:

```mermaid
flowchart TD
    A[Intent YAML] -->|Validated| B[Ansible Playbook]
    B -->|Generates| C[Blueprint TOML]
    B -->|Generates| D[Kickstart File]
    B -->|Generates| E[Build Script]
    C & D & E -->|Consumed by| F[image-builder]
    F -->|Produces| G[ISO File]
    G -->|Copied to| H[./dist/]
```

**Key Components**:
- **Intent**: Your YAML configuration (validated against `schema/intent.schema.json`).
- **Blueprint**: TOML file consumed by `image-builder` (composed from components).
- **Kickstart**: Automated installer configuration.
- **Build Script**: Shell script that invokes `image-builder`.

Sources: [playbooks/build.yml](playbooks/build.yml#L1-L93), [roles/osbuild/README.md](roles/osbuild/README.md#L1-L100)

---
## Troubleshooting
| Issue | Cause | Solution |
|-------|-------|----------|
| `just iso` fails with validation error | Invalid intent | Run `just validate-intents` and fix the error. |
| Build hangs at "Wait for image-builder" | Normal behavior | Use `just watch` to monitor progress. |
| `image-builder` not found | Missing dependency | Run `just check-host` to verify the builder. |
| ISO too large for disk | `disk.size_gib` too small | Increase `disk.size_gib` in the intent. |
| Build fails with exit code | Component or repo issue | Check `build-failure-*.log` on the builder. |

Sources: [docs/just-for-dummies.md](docs/just-for-dummies.md#L50-L80)

---
## Next Steps
After building your first ISO, explore these topics:
1. **[Essential Justfile Recipes](3-essential-justfile-recipes)**: Learn all `just` recipes for builds, tests, and package tracking.
2. **[Component-Based Blueprint Composition](9-component-based-blueprint-composition)**: Understand how components are merged into blueprints.
3. **[OpenSCAP Hardening Profiles](10-openscap-hardening-profiles-cis-pci-dss-hipaa)**: Apply hardening profiles like CIS L2, PCI-DSS, or HIPAA.
4. **[Validating Intents Against Schema](5-validating-intents-against-schema)**: Deep dive into schema validation.

---
## Quick Reference Commands
| Command | Description |
|---------|-------------|
| `just setup` | Install dependencies |
| `just doctor` | Check external tools |
| `just check-host` | Verify builder host |
| `just intents` | List available intents |
| `just iso <name>` | Build an ISO from an intent |
| `just fetch <name>` | Copy ISO to `./dist/` |
| `just watch` | Monitor build progress live |
| `just validate-intents` | Validate all intents |
| `just lint` | Run linters (ansible-lint, rubocop, shellcheck) |