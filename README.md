# OSBuild Image Builder & Package Tracker

Dedicated repository for composing and building custom OS appliances, immutable bootc containers, and installer ISOs across **Fedora**, **AlmaLinux**, and **Rocky Linux** using Red Hat `image-builder` and `osbuild`. It is the floor of a three-repository stack — the companion `workstation` repository converges the machines these images install; see [Where This Sits](#where-this-sits).

## Why This Exists

An installer ISO is an unusual thing to keep as a personal artifact. Images
are normally institutional property — built by a platform team, stamped by a
pipeline, consumed by a fleet — and the individual keeps, at most, dotfiles:
the user layer, version-controlled, portable, and silent about the machine
underneath. This repository is the complement to its sibling across the hall,
the `workstation` repository: that one converges machines into correctness
after they exist, and this one composes correctness into the machine before
it exists. One is the verb; the other is the noun. The floor, and the
building raised on it.

This discipline is older than the tooling, and it was learned before Docker
made immodesty fashionable. In the same vSphere years behind a global travel
website that calibrated what scale means, a great deal of time went into
kickstarts: trimming the image as bare as it could be made without sacrificing
anything the application on top needed. When load moved, machines spun up to
meet it, and when a change was behind the load, the answer was not to update a
running estate but to re-image — the change landed as a new image, and the
machine was re-made in seconds. I am fudging the number; the satisfaction is
recalled accurately.

Which is what this repository is, at the core, for: easy to restore — an intent becomes a bootable ISO that installs the machine unattended, so the workstation is re-made in minutes, not hours. Dotfiles
manage the user layer well — drift with a changelog — but they do
not capture the machine, and trying to capture the state of this current
workstation so that it can be replicated has been slow toil, the kind where a
person occasionally stops to wonder whether the attention is being spent on
something that does not deserve it. The question is recorded here because it
has not been retired, only provisionally answered each time an image boots.

The provisional answer is enough. If what I want out of this works — at least
for me — then the position is validated, and when assistance is offered to
anyone who may need it, an enterprise or a small business or otherwise, it can
be offered without hesitation. The restore point is the credential. The machinery that produces it takes the discipline seriously even where the scale does not
obviously require it. Component files are the only package data, audited
against the repositories they cite; intents are validated against a formal
schema before any task may act; the hardening profiles are borrowed from
institutions with auditors — CIS L2 Workstation, HIPAA, PCI-DSS — and applied
to a fleet whose entire audit committee shares one desk. The images are built
on members of the very fleet they are meant to restore, which the author
chooses to find tidy rather than circular. And the final acceptance test
cannot run in CI: install the hardened image on the physical test laptop and
live on it for 48 hours. The machine has to survive its author; that is the
bar.

The repository that embodies this discipline is laid out as follows:

## Repository Structure

```text
├── osbuild.yml                  # Root bootc / VM image playbook (= playbooks/osbuild.yml)
├── composer_cli.yml             # Alternative root build playbook (osbuild-composer daemon)
├── ansible.cfg                  # Ansible configuration
├── inventory/                   # Host inventories (builder nodes: gir, tinybot)
│   └── hosts.yml
├── playbooks/
│   ├── build.yml                # Installer ISOs: one playbook, driven by an intent
│   ├── osbuild.yml              # Host-native bootc image or VM disk image (no ISOs)
│   ├── composer_cli.yml         # Alternative daemon-driven builder playbook
│   ├── osbuild-fedora44-vagrant.yml # Fedora 44 minimal headless Vagrant box (.box)
│   └── osbuild-rocky-cuda-container.yml
├── schema/
│   └── intent.schema.json       # What an intent may say (validated before any task)
├── profiles/                    # Your intents (gitignored) ...
│   └── examples/                # ... and the committed examples, one per ISO variant
├── roles/                       # Standalone Ansible roles
│   ├── osbuild/                 # Primary osbuild image composer role (image-builder CLI)
│   └── composer_cli/            # Alternative composer-cli role (osbuild-composer daemon)
├── scripts/
│   └── package_tracker.py       # TUI and CLI tool for the component files' package lists
├── tests/                       # pytest suite: intents, disk sizing, tailoring, parity, remote
│                                # logging e2e, manifest (build host) and VM install (KVM)
├── requirements.txt             # Python dependencies
├── .agents/
│   └── skills/
│       └── syncopated/          # Syncopated appliance builder agent skill
└── .claude/
    └── skills/
        └── syncopated/          # Same SKILL.md, for Claude Code
```

---

## Where This Sits

### The three repositories

Three repositories provision one machine, in order, and this one is the floor:

| Layer | Repository | Transforms |
|---|---|---|
| **0 — base image** | `osbuild` (this repository) | an intent into a blueprint, a build script, and a bootable ISO |
| **1 — host** | `workstation` (`~/WorkspaceV3/Syncopated/workstation`) | an installed system into a converged one, through `ansible-pull` of `local.yml` |
| **2 — user** | dotfiles (yadm) | a converged host into a user environment, through `yadm clone` and `yadm bootstrap` |

The image-building roles and blueprints lived in `workstation` until they moved
here; `workstation/AGENTS.md` records the move. The two repositories share the
builder hosts (`gir`, `tinybot` — this repository's `builder` group) and the
`syncopated` skill: the Specifier phase of `workstation`'s 6-phase workflow
crosses into this repository to design an image.

### How the image hands off

This repository composes the floor; converging a running machine belongs to
Layer 1. The handoff runs through one injected script:

1. `roles/osbuild/tasks/blueprint.yml` injects the first-login splash —
   `/usr/local/bin/syncopated-firstboot`, its launcher, and its XDG autostart
   entry — into every prepared blueprint, gated by `osbuild_firstboot_enabled`
   (on by default; container builds switch it off).
2. At first graphical login the splash updates the system, sets up the language
   toolchains, runs `sudo ansible-pull` **only when the image carries
   `/etc/syncopated-ansible-pull.conf`**, then offers a reboot and sets the
   default boot target.
3. The playbook writes that file only when both `osbuild_ansible_pull_repo` and
   `osbuild_ansible_pull_args` are set (role defaults: `""` and `[]`). The
   intent schema has no such field — an intent cannot arm the pull; a playbook
   can. The skip and run paths are covered by
   `roles/osbuild/tests/firstboot/firstboot.bats`.
4. The splash then offers the user layer: it downloads yadm to `~/.local/bin`
   when it is missing and prints the clone and bootstrap commands without
   running them.

One path is deliberately shared. When Layer 1 runs on an image built here — the
armed first-login pull — `workstation`'s `common` role deploys its own
`syncopated-firstboot` to `/usr/local/bin/syncopated-firstboot`, overwriting
the injected splash at the same path — single ownership, next writer wins; the
handoff itself is recorded in `workstation/docs/end-to-end-validation.md`.

### What this repository does not do

- **It does not converge a running host.** Convergence is Layer 1's job
  (`ansible-pull --tags system local.yml`); the user layer is Layer 2's.
- **An intent-built ISO does not converge at first login.** Without a playbook
  setting `osbuild_ansible_pull_repo` and `osbuild_ansible_pull_args`, the
  splash's pull step is skipped: the system updates itself, installs yadm's
  binary and prints the dotfiles commands — but `local.yml` never runs, so no
  host convergence happens.
- **No single run has yet been validated end to end across both repositories.**
  Each repository proves its own stages; the composition is validated at the
  seams — the ISO, the injected splash, the pull entry point. The full
  boundary, including the compositions that remain unvalidated, is stated in
  `workstation/docs/end-to-end-validation.md`.

---

## Package Tracker (`scripts/package_tracker.py`)

The component files are the only package data. A *target* is one `roles/osbuild/files/<distro>/<major>/<arch>/` directory: `rocky/10/x86_64`, `rocky/9/x86_64`, `almalinux/10/x86_64`, `fedora/43/x86_64` or `fedora/44/x86_64`. The tracker lists, searches, adds and removes packages in `<target>/components/*.yml`. The tracker touches only the `packages:` list of one file: comments, key order and the order of existing packages stay, and it appends new packages.

### CLI

```bash
# Components of a target, with label and package count
python3 scripts/package_tracker.py list --target rocky/10/x86_64

# Every target/component that contains a matching package
python3 scripts/package_tracker.py search nvidia

# Add packages (--verify checks the target's repos first; @groups skip the check)
python3 scripts/package_tracker.py add --target rocky/10/x86_64 base htop fastfetch --verify

# Remove packages (the last package of a component cannot be removed)
python3 scripts/package_tracker.py remove --target rocky/10/x86_64 base htop

# Audit a component, or a whole target, against the repos
python3 scripts/package_tracker.py verify --target rocky/10/x86_64 base
```

### Choosing an Intent's (or a Playbook's) Components

`playbook` edits the `components` list of an intent (`profiles/*.yml`) or the `osbuild_blueprint_components` list of a playbook without touching anything else in the file. The target comes from the file's `distro` / `osbuild_distro`.

```bash
python3 scripts/package_tracker.py playbook profiles/my-workstation.yml list
python3 scripts/package_tracker.py playbook profiles/my-workstation.yml add gui-toolkit --after fonts
python3 scripts/package_tracker.py playbook profiles/my-workstation.yml remove cockpit multimedia
```

`list` shows every component of the target with `[x]` for the selected ones. `add` refuses names that have no component file for that target, and `remove` refuses to empty the list. In the TUI, choose **Components in a playbook** for a checkbox list of playbooks and intents.

`--target` is required for every command except `search`; without it the command exits with status 2 and lists the available targets. A unique prefix such as `rocky/10` works too.

If another component of the same target already has a package, `add` prints a warning naming that component and refuses the package unless you pass `--force`.

### Interactive Mode (TUI)

```bash
python3 scripts/package_tracker.py tui
```

The TUI asks for a target only when more than one exists, then lists the components (label and package count). Choosing one opens a submenu:

- **Edit packages**: a checkbox list with every package checked. Unchecked packages are removed after a confirmation that lists them.
- **Add packages**: type names (space or comma separated), optionally verify them, and confirm when another component already has a name.
- **Show details**: label, `repo_urls`, `services`, `kernel_args` and `fragment`.
- **Back**: returns to the component list, whose own **Back** returns to the target list.

### Where Package Lists Are Defined

Component files carry all package data; static blueprints (`osbuild_static_blueprint_path`) are hand-written and outside the tracker. To add a package to every workstation build, add it to the matching component in each target that provides the name (`search` shows where a name already lives). Before adding a name, confirm the target repository provides it, or use `add --verify`:

```bash
dnf repoquery -q --repofrompath=r,<repo URL> --repo r --qf '%{name} %{repoid}\n' <package>
```

The full procedure (new repositories, removals, verification) is in [SKILL.md, section 4](.claude/skills/syncopated/SKILL.md).

---

## Building Installer ISOs from an Intent

An intent describes one workstation: distro, components (hardware and software stack), hardening profile, disk, users, locale and remote logging. `schema/intent.schema.json` defines it; `profiles/examples/` has one example per supported ISO variant.

```bash
cp profiles/examples/rocky-10-2-workstation-openscap-cis-l2-workstation.yml profiles/studio.yml
$EDITOR profiles/studio.yml                    # name, hostname, disk.size_gib, users, locale
ansible-playbook playbooks/build.yml -e @profiles/studio.yml
bash /var/tmp/osbuild-images/build-<name>.sh   # builds <name>-<commit>.iso
```

The play validates the intent before anything else and stops naming the offending field (`intent.disk.size_gib: 10 is less than the minimum of 32`). It writes, owned by you, mode `0644` (`0600` with remote logging, whose client key is in the blueprint and image; the credentials file is always `0600`):

| File | Content |
|---|---|
| `<name>.toml` | Blueprint with the kickstart: users, locked root, the disk layout |
| `build-<name>.sh` | Runs `image-builder build` with the components' extra repositories |
| `<name>.credentials.txt` | The initial password of each user, `syncopated` by default (also printed once at the end of the play) |

**The install asks nothing except the LUKS passphrase** (shown only when `disk.encrypt` is true). Boot the ISO and walk away: the installer picks the target disk (install media, removable, read-only and USB disks excluded; NVMe first, then the largest), shows a 30-second countdown on a console naming the disk's model, serial and size (any key aborts), and installs. The only possible prompt is the LUKS passphrase when `disk.encrypt` is true. Each user signs in with the temporary password and chooses a new one (GDM asks); root is locked, `wheel` uses sudo. Every user signs in with the initial password `syncopated`; the play hashes it with a fresh random salt on every run, and only the SHA-512 hash reaches the ISO.

**Disk.** Volume sizes are computed when you generate, from `disk.size_gib` (declare the disk in GiB: a 512 GB disk is 476 GiB). A smaller disk aborts the install with both sizes on screen; a larger one gives the surplus to `/home`. `disk.serial` pins the install to one disk (`lsblk -dno SERIAL`). `hardening: none` gets `/`, `/usr`, `/var`, `/home`; any hardening profile gets the compliant layout with separate `/var/tmp`, `/var/log` and a `nodev,nosuid,noexec` `/var/log/audit` (4 GiB for CIS and PCI-DSS, 10 GiB for HIPAA). `nvidia`/`cuda-container` raise `/usr` to 80 GiB.

**Hardening** (`cis-l2-workstation`, `pci-dss`, `hipaa`; Rocky 10 and AlmaLinux 10 — the schema rejects a hardening profile on any other distro) applies the stock OpenSCAP profile at build time tailoring it for a standalone workstation with no central log collector:

- auditd rotates within a fixed cap (`max_log_file` × `num_logs` = 32 MB × 16 for CIS and PCI-DSS, 64 MB × 32 for HIPAA) and does not halt, suspend or drop to single-user mode: `admin_space_left_action` and `disk_full_action` rotate, `disk_error_action` logs.
- Below 25 % free on `/var/log/audit`, `syncopated-audit-warn` logs a warning to the journal, writes a motd and Cockpit banner, and shows `wheel` users a GNOME critical notification that returns at each login while the condition holds.
- CIS and PCI-DSS drop the per-syscall `dac_modification_*` and `file_deletion_events_*` rules, which fire on every file save and rename of a desktop session. CIS also drops the `unsuccessful_file_modification_*` rules, which log every failed read of `/proc/<pid>/*` by htop, top and system monitors. HIPAA keeps every audit rule.
- `password_min_length` (CIS and PCI-DSS) sets the minimum password length the profile enforces; by default CIS requires 14 characters, PCI-DSS 12.
- The deviations are unselected in the tailoring, not overridden afterwards. `sudo syncopated-scan` evaluates the host against the stock and the tailored profile and writes HTML and ARF reports to `/var/lib/syncopated/scans/<timestamp>/`; the tailored report lists the deviations as not selected.

**Remote logging** is off by default. `remote_logging: {enabled: true, url: https://logs:19532, ca_cert, client_cert, client_key}` (PEM text or controller paths) is the only change needed to ship the journal, audit events included, with `systemd-journal-upload` over mTLS. An unreachable log host does not affect the workstation's operation; the uploader logs the failure and retries every 30 s.

Build-host details an intent never sets are derived by the role: the image type, the extra repositories (Rocky CRB, Plus and RT, CUDA, ... come from the components' `repo_urls`; the build host's own repositories never reach another distribution's compose), the openscap component, `/usr` sizing for CUDA, and no blueprint user next to the kickstart. Your intents live in `profiles/` (gitignored); only `profiles/examples/` is committed. `passlib` must be importable by the controller's Python (`dnf install python3-passlib`); the play checks before anything else.

### Other Images

Containers, bootc images, and Vagrant boxes keep their playbooks:

```bash
# Rocky Linux 10.2 CUDA Application Container → /var/tmp/osbuild-images/rocky-10-2-cuda-container-<commit>.tar
ansible-playbook playbooks/osbuild-rocky-cuda-container.yml

# Host-native bootc container image (or -e osbuild_build_bootc=false -e osbuild_image_type=qcow2)
ansible-playbook osbuild.yml
bash /var/tmp/osbuild-images/build-workstation.sh   # → quay.io/syncopated/workstation:latest

# Fedora 44 Minimal Headless Vagrant Box (Libvirt)
ansible-playbook playbooks/osbuild-fedora44-vagrant.yml
bash /var/tmp/osbuild-images/build-fedora-44-vagrant-minimal.sh
vagrant box add --name syncopated/fedora44-minimal /var/tmp/osbuild-images/fedora-44-vagrant-minimal-*.box
```

### Key Role Options

| Variable | Default | Description |
|---|---|---|
| `osbuild_distro` | Auto-detected | Target OS (e.g. `fedora-44`, `fedora-43`, `rocky-10.2`, `almalinux-10.2`) |
| `osbuild_image_type` | Auto-detected | `image-installer`, `minimal-installer`, `qcow2`, `container`, `generic-vagrant-libvirt`, `generic-vagrant-virtualbox` |
| `osbuild_only_generate` | `true` | Generates blueprint and build script without running image-builder |
| `osbuild_build_bootc` | `false` | Set `true` to build a bootc container image |
| `osbuild_blueprint_components` | per distro in `osbuild.yml` | Component files (`files/<distro>/<major>/<arch>/components/<name>.yml`) the blueprint is composed from. The only variable that selects packages; an intent sets it from `components` + `hardening` |
| `osbuild_extra_packages` | `[]` | Additional packages for component blueprints; static blueprints ignore it |

The intent maps to the remaining role variables (`osbuild_hardening`, `osbuild_disk_*`, `osbuild_users`, `osbuild_remote_logging`, ...); see `roles/osbuild/tasks/intent.yml` and the role README.

### Progress record schema

Every build writes one JSON object per line to `{{ osbuild_log_dir }}/{{ osbuild_blueprint_name }}-<epoch>.progress.jsonl`. `{{ osbuild_log_dir }}/current.progress.jsonl` is a symlink to the newest file; earlier files are kept. The `osbuild_image_build` module, the `osbuild-progress-parse` CLI (manual `build-<name>.sh` runs), `tasks/build_poll.yml` and `bin/osbuild-progress` all read or write this format. Files are root-owned with mode `0644`.

| Field | Type | Meaning |
|---|---|---|
| `ts` | String | ISO 8601 timestamp with a UTC offset |
| `event` | String | `"phase"`, `"stage"`, `"log"` or `"result"` |
| `phase` | String or null | `"depsolve"`, `"manifest"`, `"build"` or `"export"` |
| `pipeline` | String or null | osbuild pipeline of the current stage (`build`, `os`, `image`, `qcow2`, ...) |
| `stage` | String or null | current osbuild stage, e.g. `org.osbuild.rpm` |
| `step` | Integer or null | running ordinal of the current stage |
| `total` | Integer or null | total stage count; null because image-builder does not print it |
| `elapsed_s` | Integer | whole seconds since the build started |
| `message` | String or null | the output line, credentials redacted, at most 4096 characters |

The last line of every file is a `"result"` record. It adds three fields:

| Field | Type | Meaning |
|---|---|---|
| `status` | String | `"FINISHED"` or `"FAILED"` |
| `image_path` | String or null | absolute image path inside the build directory; null on failure |
| `exit_code` | Integer | image-builder's exit code |

The module writes a header `"log"` record first, with the message `build blueprint=<name> distro=<distro> image_type=<type>`.

---

## Alternative Workflow: `composer_cli` (Builds Through the osbuild-composer Daemon)

In addition to the primary `osbuild` role (which invokes Red Hat's unified `image-builder` CLI directly), the repository provides `roles/composer_cli` as an alternative daemon-driven workflow.

`composer_cli` provisions the `osbuild-composer` systemd service, configures distribution repositories (RPMFusion, CRB, EPEL), deploys declarative blueprints to `/etc/osbuild-composer/blueprints/`, and uses `composer-cli` (Fedora) or `weldr-client` (EL 9/10) over the Weldr socket API.

### Execution

```bash
# Provision osbuild-composer and push blueprint to builder hosts (gir, tinybot)
ansible-playbook composer_cli.yml

# Or execute with custom parameters and start compose immediately
ansible-playbook composer_cli.yml \
  -e composer_cli_blueprint_name="workstation" \
  -e composer_cli_compose_type="qcow2" \
  -e composer_cli_start_compose=true
```

Composes land in `/var/lib/osbuild-composer/outputs`; fetch one with `composer-cli compose image <UUID>`.

For full options and architectural comparison, see [`roles/composer_cli/README.md`](roles/composer_cli/README.md).

---

## Agent Skill

This repository includes the **Syncopated Appliance Builder Skill** at `../../.agents/skills/syncopated`, with an identical copy at `.claude/skills/syncopated/SKILL.md` for Claude Code. Edit both copies together.

The skill turns a plain-language request into an **intent file** under `profiles/` (installer ISOs) or a playbook (containers, bootc), generates the blueprint and build script, and verifies them. It generates the blueprint and build script but does not run them; the final step is yours: `bash /var/tmp/osbuild-images/build-<name>.sh`. Invoke it from Claude Code:

```text
/syncopated <request>
```

### How a Request Is Handled

1. **Clarify.** Up to three questions, asked only when the request leaves something open: image kind (installer ISO, application container, bootc image, qcow2), distro and version as `image-builder list` names it, hardware stack, hardening profile, disk size and users for ISOs.
2. **Write the intent.** Start from the closest `profiles/examples/*.yml`, save it as `profiles/<name>.yml`, and set what the request says. Containers and bootc images start from their playbooks instead.
3. **Verify.** `ansible-playbook playbooks/build.yml -e @profiles/<name>.yml` (validates the intent first), `shellcheck` on the build script, an `image-builder manifest` depsolve with `ksvalidator -v RHEL10` on the kickstart, and `ansible-lint`. The manifest RPM list is inspected, not just its exit code.
4. **Report.** The build command, where the initial passwords are, what was verified, and what was not (no image built, no VM install test).

### Examples

Each prompt below is a starting point; the skill asks about anything the prompt leaves out.

**A new workstation ISO**

```text
/syncopated Rocky Linux 10.2 workstation ISO with NVIDIA drivers for a 1 TB NVMe laptop, user ada
```

The closest example is `profiles/examples/rocky-10-2-workstation-nvidia-components.yml`; the result is `profiles/<name>.yml` with `disk.size_gib: 931`, user `ada`, and the generated files in `/var/tmp/osbuild-images`.

**A hardened workstation**

```text
/syncopated same, hardened with CIS Level 2, pinned to the laptop's disk serial S5GXNF0R123
```

Sets `hardening: cis-l2-workstation` and `disk.serial`. The compliant disk layout, the workstation audit tailoring and `syncopated-scan` follow from the hardening profile.

**Shipping logs to a log host**

```text
/syncopated turn on remote logging to https://logs.lan:19532 with the certificates in ~/pki
```

Sets `remote_logging.enabled: true` with `url`, `ca_cert`, `client_cert` and `client_key`; nothing else changes.

**An application container**

```text
/syncopated CUDA application container on Rocky 10.2 for running PyTorch jobs
```

"Container" is ambiguous, so the skill asks whether an OCI application image or a bootc OS image is wanted. For an application container it installs `cuda-toolkit` rather than the `cuda` meta package (which would pull in the kernel module), disables the kickstart, firstboot and Flathub injection, and tags the output so the build script can `podman load` it. The host supplies the GPU driver:

```bash
podman run --device nvidia.com/gpu=all <image>
```

**Adding a package to the workstation builds**

```text
/syncopated add perl-IPC-Cmd and perl-FindBin to the default workstation packages
```

The skill searches the component files with `scripts/package_tracker.py search` for each name, confirms the target repositories provide it, and adds it to the matching component of every target that has the name. Names that exist only on some distributions are left out of the others, with a comment saying so. The commit convention is `➕ chore(packages): …`. A one-off package for one machine goes into that intent's `extra_packages` instead.

**Removing a package**

```text
/syncopated drop htop from the Rocky workstation builds
```

The skill also removes what exists only for that package: component `services:` units, `kernel_args`, fragments, and `repo_urls`. Removing a package explicitly does not exclude a package that another package requires, so the skill checks the generated RPM list afterwards.

**Keeping the skill current**

```text
update the skill instructions to reflect the latest codebase @.claude/skills/syncopated/ @.agents/skills/syncopated/
```

Both copies change together, and the README table in [Where Package Lists Are Defined](#where-package-lists-are-defined) should be checked against the result.

### Verification Commands

The skill runs these before reporting; the same commands work by hand against any generated build.

```bash
ansible-playbook playbooks/build.yml -e @profiles/<name>.yml
shellcheck /var/tmp/osbuild-images/build-<name>.sh
ansible-lint

# Depsolve without building; run in bash (zsh does not word-split the repo flags)
bash -c 'image-builder manifest image-installer --distro rocky-10.2 --arch x86_64 \
  --blueprint <name>.toml --extra-repo <URL> > m.json'
```

The test suites (`python3 -m pytest tests`, `bats -r roles/osbuild/tests`, the role's `validate_*.yml` playbooks) are listed in [SKILL.md, section 5](.claude/skills/syncopated/SKILL.md), with the build-host-only manifest test and the unattended QEMU install test (`tests/vm/run-install-test.sh`).

> **Note:** `image-builder build` prints scriptlet errors from `grub2-probe` and `dracut` (no `/dev/log`, no block devices in the sandbox). These are expected; a failed osbuild stage or a non-zero exit code is the real signal.

---

## Architecture Roadmap

Installer ISOs are generated from a validated intent and install unattended, with OpenSCAP profiles tailored for standalone artist and developer workstations that have no external log server. Phases 1–4 and the remote logging switch of phase 5 are implemented (see [Building Installer ISOs from an Intent](#building-installer-isos-from-an-intent)); the remaining acceptance step is the 48-hour burn-in on the physical test laptop (below).

See the complete goal package at [`goals/standalone-workstation-hardening/goal.md`](goals/standalone-workstation-hardening/goal.md) for detailed specifications and acceptance criteria.

```
                      ┌────────────────────────────────────────┐
                      │   User / Wizard Intent Profile         │
                      │       (profiles/<machine>.yml)         │
                      └──────────────────┬─────────────────────┘
                                         │ Validates against schema/intent.schema.json
                                         ▼
                      ┌────────────────────────────────────────┐
                      │       Universal Build Playbook         │
                      │         (playbooks/build.yml)          │
                      └────────┬───────────────────────┬───────┘
                               │                       │
               Generation-Time │                       │ OpenSCAP Tailoring &
               Disk Layout     │                       │ Credentials Engine
                               ▼                       ▼
    ┌───────────────────────────────────┐    ┌───────────────────────────────────┐
    │     Deterministic Kickstart       │    │     Hardened Blueprint Recipe     │
    │  - Fixed logvol computed sizes    │    │  - Audit log rotation (capped)    │
    │  - /home takes a larger disk's    │
    │    surplus; reserve stays free    │    │  - Non-halting disk full actions  │
    │  - 30s abort countdown on a tty   │    │  - Desktop noise rules unselected │
    │  - Zero interactive spokes        │    │  - Initial password + forced chage│
    └─────────────────┬─────────────────┘    └─────────────────┬─────────────────┘
                      │                                        │
                      └──────────────────┬─────────────────────┘
                                         │ image-builder compose
                                         ▼
                      ┌────────────────────────────────────────┐
                      │      Personalized Unattended ISO       │
                      │  Plug in -> auto install -> first boot │
                      └────────────────────────────────────────┘
```

### Phase 1: OpenSCAP Tailoring & Standalone Audit Policy *(implemented)*
- **Log Rotation & Retention Capping**: Replace default unbounded logging (`keep_logs`) with bounded rotation (512 MB cap for CIS/PCI, 2 GiB for HIPAA) to prevent `/var/log/audit` exhaustion.
- **Fail-Safe Workstation Execution**: Convert single-user/halt actions (`admin_space_left_action`, `disk_full_action`) to `rotate` and `syslog`, guaranteeing that log volume pressure never halts the physical machine.
- **Proactive User Warning**: Install `/usr/local/sbin/syncopated-audit-warn` to trigger persistent GNOME critical notifications for `wheel` users, motd/Cockpit banners, and prioritized journal alerts when capacity drops below 25%.
- **Desktop Noise Filtering**: Unselect high-frequency desktop syscall rules (`dac_modification_*`, `file_deletion_events_*`; CIS L2 also `unsuccessful_file_modification_*`) for CIS L2 and PCI-DSS, while retaining full audit coverage for the HIPAA assessment profile.
- **Integrated Audit & Compliance Tooling**: Package `/usr/local/bin/syncopated-scan` to perform automated dual-profile audits (stock vs tailored) exporting HTML and ARF reports to `/var/lib/syncopated/scans/`.

### Phase 2: Generation-Time Deterministic Disk Sizing *(implemented)*
- **Predictable Volume Allocations**: Eliminate complex runtime `%pre` weight and volume calculations in Anaconda; compute exact partition and LV sizes at build time from the declared `disk.size_gib`.
- **Flexible Space Utilization**: Allocate fixed slices for `/`, `/usr`, `/var`, `/var/tmp`, `/var/log`, and `/var/log/audit`, with `/home` and `/var` sharing the rest by weight; on a disk larger than declared the surplus goes to `/home` while the reserve stays unassigned in `vg00`.
- **Safe Drive Target Selection**: Preserve automated drive discovery (NVMe-first, non-removable) while introducing a 30-second countdown on its own virtual console (tty1 belongs to Anaconda's tmux) with an instant abort key and optional drive serial number verification.

### Phase 3: Personalized, Unattended Installation & Credentials *(implemented)*
- **Zero Interactive Installer Friction**: Suppress root password, user creation, and partition spokes in Anaconda for fully unattended deployments.
- **Initial Credentials**: Every user (and root, when `root.enabled`) gets the initial password `syncopated` (`osbuild_initial_password`); only its SHA-512 hash is in the kickstart, and enforce mandatory password changes on initial GDM login via `chage -d 0`.
- **Component-Derived Group Membership**: Aggregate supplementary user groups from selected components (e.g., `libvirt` from `containers-virt`, `render` and `video` from `intel-oneapi`) combined with administrative `wheel` access.
- **Artifact Permissions**: Blueprints, build scripts and ISOs are `0644` (`osbuild_output_mode`), `0600` when remote logging embeds the client key; the credentials file is always `0600`.

### Phase 4: Intent Specification & Single Build Engine *(implemented)*
- **Formal Schema Enforcement**: Define `schema/intent.schema.json` to validate distro, hardware components, hardening profile, disk sizing, and identity.
- **Universal Build Playbook**: Replace disparate per-variant build playbooks with `playbooks/build.yml` executing `role: osbuild` against profile configurations.
- **Example Catalog Migration**: Transition existing variant configurations into committed example intents in `profiles/examples/`.

### Phase 5: Pluggable Remote Logging & Advanced Protections
- **Turnkey Remote Log Shipping** *(implemented)*: Provide a simple `remote_logging.enabled` toggle to ship systemd and audit journals to a remote collector over mTLS via `systemd-journal-upload`.
- **AI Credential & Secret Segmentation** *(Future Goal)*: Apply PCI-inspired separation patterns to LLM provider API keys and agent execution contexts.
- **Self-Service CLI & Web UI** *(Future Goal)*: Introduce an interactive CLI wizard and lightweight web interface wrapping the intent generator.

### Acceptance: 48-hour burn-in on the test laptop

The last acceptance step cannot run in CI: install the CIS example (or your own hardened intent) on the physical test laptop, use it normally for 48 hours, then check that the audit volume stayed at or under its rotation cap and the machine never halted or went single-user:

```bash
sudo du -sh /var/log/audit                       # at or under 512 MB (CIS, PCI-DSS) / 2 GiB (HIPAA)
df -h /var/log/audit
sudo ls -l /var/log/audit                        # audit.log + at most num_logs - 1 rotated files
journalctl -b -0 --since -48h -t syncopated-audit
last -x shutdown reboot runlevel | head          # no unexpected halts or runlevel 1
uptime
sudo syncopated-scan                             # tailored report: deviations "not selected"
```

