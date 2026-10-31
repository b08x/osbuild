# just Recipes for Dummies

You have not read the README. Fine. Every command below is a `just` recipe —
run it from the repository root. `just` with no arguments lists every recipe
with a one-line description.

Run these once per machine before anything else:

| Command | What it does |
|---|---|
| `just setup` | installs the controller's dependencies: `.venv`, Ansible collections, the Ruby bundle (no sudo) |
| `just doctor` | prints each external tool as found or missing (bats, shellcheck, ansible-lint, rsync, ssh, vagrant, ksvalidator) |
| `just check-host` | checks ssh, passwordless sudo and `image-builder` on the builder |

Every build recipe runs on a builder host: `tinybot` by default. Use the other
builder with `just host=gir <recipe>` or `OSBUILD_HOST=gir just <recipe>`.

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

   While it runs, the play sits on one task: "Watch the build progress until
   the job finishes". That is the silent watch task. It blocks there until the
   image is done — up to four hours — and prints no live progress to your
   terminal. The play is not hung; it is building. At the end the play prints
   the result: `BUILD COMPLETED SUCCESSFULLY` with the output file
   (`/var/tmp/osbuild-images/<name>-<commit>.iso`) and the progress file the
   build wrote, or `Image build failed.` pointing at a
   `build-failure-*.log` on the builder that records the exit codes, the
   command and the captured output. Live progress while you wait is the next
   section.

5. Get the ISO onto this machine:

   ```bash
   just fetch studio
   ```

   Copies every `<name>-*` artifact from the builder to `./dist/`.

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

`just watch` watches `tinybot`. For the other builder:

```bash
just host=gir watch
```

(`OSBUILD_HOST=gir just watch` works too.) Extra arguments pass through to
the viewer: `just watch --exit-on-done` quits by itself once every panel
shows a result. The raw viewer, `bundle exec bin/osbuild-progress`, shows
both builders at once; the recipe pins one builder like every other recipe.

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

## 5. When something breaks

1. `just doctor` — says which tool is missing.
2. `just check-host` — says whether ssh, passwordless sudo or image-builder
   is the problem on the builder.
3. `just iso studio --check` — a dry run of the whole play; trailing
   arguments go to `ansible-playbook`.
4. Read "Verifying a Generated Build" in the README before trusting a
   failure: `grub2-probe` and `dracut` scriptlet errors in build output are
   expected in the build sandbox. A failed osbuild stage or a non-zero exit
   code is the real signal.
5. The ansible-lint quirk: `just lint` runs the *system* `ansible-lint` —
   `just setup` does not install it, and it never sees the `.venv`'s ansible
   CLI. When a system ansible-lint and ansible-core mismatch (for example
   ansible-lint CLI 2.18.2 against ansible-core 2.18.18rc1), `just lint` dies
   on import errors that have nothing to do with this repository. Fix the
   system install (reinstall ansible-lint system-wide, e.g. with `pipx`),
   not the repo.
