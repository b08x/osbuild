# just Recipes for Dummies

You have not read the README. Fine. Every command below is a `just` recipe —
run it from the repository root. `just` with no arguments lists every recipe
with a one-line description.

This file is the type-first part of a three-part manual: the why lives in
[../README.md](../README.md) (word definitions in its
[This Manual](../README.md#this-manual) section), the machinery in
[../roles/osbuild/README.md](../roles/osbuild/README.md). Coding agents: your
onboarding is [For Coding Agents](../README.md#for-coding-agents) in the
root README.

Run these once per machine before anything else:

| Command | What it does |
|---|---|
| `just setup` | installs the controller's dependencies: `.venv`, Ansible collections, the Ruby bundle (no sudo) |
| `just doctor` | prints each external tool as found or missing (bats, shellcheck, ansible-lint, rsync, ssh, vagrant, ksvalidator) |
| `just check-host` | checks ssh, passwordless sudo and `image-builder` on the builder |

Every build recipe runs on a builder host: `tinybot` by default — currently the
only host in the `builder` group (`gir` is commented out in `inventory/hosts.yml`;
re-enable it there before `just host=gir <recipe>` or `OSBUILD_HOST=gir just <recipe>`).

## 1. Build a workstation ISO

1. See what intents exist:

   ```bash
   just intents
   ```

   You get every file in `profiles/` (yours) and `profiles/examples/`
   (committed examples, one per ISO variant), marked `local` or `example`.

2. Copy the closest example into `profiles/`:

   ```bash
   cp profiles/examples/rocky-10-2-workstation-openscap-cis-l2-workstation.yml profiles/studio.yml
   ```

3. Edit the few fields that matter in `profiles/studio.yml`:

   | Field | What it is |
   |---|---|
   | `intent.name` | the image name; the ISO is named after it |
   | `intent.hostname` | the hostname the installed machine gets |
   | `intent.users` | accounts to create; the initial password is `syncopated`, changed on first login |
   | `intent.disk.size_gib` | the target disk size in GiB, minimum 32 (a 512 GB disk is 476 GiB) |

4. Build:

   ```bash
   just iso studio
   ```

   `just iso` takes a path, a name in `profiles/`, or a name in
   `profiles/examples/`. The play validates the intent first (and names the
   offending field if it rejects it), then builds the ISO on the builder —
   inside the play, no second step.

   - What your terminal shows: while it runs, the play sits on one task,
     "Wait for the image-builder job to finish". That is the silent wait
     task. It blocks there until the image is done — up to four hours — and
     prints no live progress to your terminal. The play is not hung; it is
     building. At the end the play prints the result: `BUILD COMPLETED
     SUCCESSFULLY` with the output file
     (`/var/tmp/osbuild-images/<name>-<commit>.iso`) and the progress file
     the build wrote, or `Image build failed.` pointing at a
     `build-failure-*.log` on the builder that records the exit codes, the
     command and the captured output. Live progress while you wait is the
     next section.

5. Get the ISO onto this machine:

   ```bash
   just fetch studio
   ```

   Copies every `<name>-*` artifact from the builder to `./dist/`.

What the fields mean, and what the play checks before it builds:
["Building Installer ISOs from an Intent"](../README.md#building-installer-isos-from-an-intent)
in the README.

## 2. Watch a build live

`just iso` is quiet on purpose; live feedback is a second terminal. While a
build recipe runs:

```bash
just watch
```

You get the TUI progress viewer: a panel for the watched builder with the
current phase, pipeline and stage, a progress bar, a rising elapsed time and
the last log lines — a green `FINISHED` banner when the build completes, a
red `FAILED` banner when it does not. Press `q` to quit.

`just watch` watches `tinybot` — currently the only active builder (`gir` is
commented out in `inventory/hosts.yml`; re-enable it to watch it):

```bash
just host=gir watch   # after re-enabling gir in the inventory
```

(`OSBUILD_HOST=gir just watch` works too, once `gir` is re-enabled.) Extra arguments pass through to
the viewer: `just watch --exit-on-done` quits by itself once every panel
shows a result. The raw viewer, `bundle exec bin/osbuild-progress`, shows
both builders at once; the recipe pins one builder like every other recipe.

The record format behind the bars, and every other way to watch a build:
["Build Progress"](../README.md#build-progress) in the README.

## 3. Manage packages

A *target* is one distro/arch directory of component files; every command
needs one (`search` does not).

| Command | What it does |
|---|---|
| `just pkg list --target rocky/10/x86_64` | lists every component of a target with its label and package count |
| `just pkg-search nvidia` | finds every target/component that contains a matching package |
| `just pkg add --target rocky/10/x86_64 base htop --verify` | adds packages to a component; `--verify` checks the target's repos first |
| `just pkg remove --target rocky/10/x86_64 base htop` | removes packages (a component always keeps one) |
| `just pkg-verify rocky/10 base` | audits a component (or a whole target) against its repos |
| `just pkg-verify-all` | audits every target; exits 1 if any fails |
| `just pkg-tui` | the interactive version of all of the above |

Targets: `rocky/10`, `rocky/9`, `almalinux/10`, `fedora/44`, `fedora/43`
(x86_64 is added for you). `just pkg <anything>` passes any other subcommand
straight through.

What a component is, and how components merge into a blueprint:
["Package Tracker"](../README.md#package-tracker) in the README.

## 4. Other images

| Command | Builds |
|---|---|
| `just bootc` | a host-native bootc container image |
| `just qcow2` | a VM disk image |
| `just vagrant` | a Fedora 44 minimal headless Vagrant box (libvirt) |
| `just vagrant-add` | fetches that box to `./dist/` and adds it to Vagrant as `syncopated/fedora44-minimal` |
| `just cuda-container` | a Rocky 10.2 CUDA application container, loaded into the builder's podman store |

Each builds inside the play and leaves artifacts in `/var/tmp/osbuild-images/`
on the builder; `just fetch <name>` copies them to `./dist/`. For names with
no intent (like `fedora-44-vagrant-minimal`), `fetch` treats the name as a
literal artifact prefix.

The bootc build path in full, variables and all:
["bootc Container Images"](../roles/osbuild/README.md#bootc-container-images)
in the role README.

## 5. When something breaks

1. `just doctor` — says which tool is missing.
2. `just check-host` — says whether ssh, passwordless sudo or image-builder
   is the problem on the builder.
3. `just iso studio --check` — a dry run of the whole play; trailing
   arguments go to `ansible-playbook`.
4. Read ["Verifying a Generated Build"](../README.md#verifying-a-generated-build)
   in the README before trusting a failure: `grub2-probe` and `dracut`
   scriptlet errors in build output are expected in the build sandbox. A
   failed osbuild stage or a non-zero exit code is the real signal.
5. The ansible-lint quirk. `just lint` runs the *system* `ansible-lint` —
   `just setup` does not install it, and it never sees the `.venv`'s ansible
   CLI. When a system ansible-lint and ansible-core mismatch (for example
   ansible-lint CLI 2.18.2 against ansible-core 2.18.18rc1), `just lint` dies
   on import errors that have nothing to do with this repository.

   Fix the system install, not the repo: reinstall ansible-lint system-wide
   (e.g. with `pipx`).

## 6. Two recipes that catch mistakes

| Command | What it does |
|---|---|
| `just validate-intents` | checks every committed example intent against `schema/intent.schema.json` (your own intent is validated by the play when you build — see §1) |
| `just lint` | ansible-lint, rubocop, shellcheck and `just validate-intents` |

Every suite and how to run it: ["Testing"](../README.md#testing) in the README.
