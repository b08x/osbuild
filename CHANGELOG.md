# Changelog

## [Unreleased]

### 🐛 Bug Fixes

- 🐛 fix(osbuild): enforce `umask 0022` in the generated build script (`templates/image-builder-build.sh.j2`) and the `osbuild_image_build` module, so installer rootfs files (`/etc/machine-id`) stay world-readable (0644) on hardened CIS `0027` build hosts
- 🐛 fix(osbuild): wait for in-play builds via `ansible.builtin.async_status` without the inline `build_poll.yml` poller; the play now directs operators to `just watch` for live progress
- 🐛 fix(components): exclude RPM Fusion NVIDIA packages (`nvidia-*`, `akmod-nvidia`, `xorg-x11-drv-nvidia*`) in the Fedora 43/44 `nvidia` components via `/etc/dnf/repos.override.d/90-nvidia-cuda-excludes.repo` (0644), so the proprietary driver stack resolves exclusively from the CUDA repo and stops conflicting with RPM Fusion kernel builds
- 🐛 fix(firstboot): source `/etc/profile.d/syncopated-path.sh` from the tty1 hook before running `syncopated-firstboot`, because `/etc/profile.d` collates `syncopated-firstboot.sh` before `syncopated-path.sh`
- 🐛 fix(firstboot): run `uv python install`/`uv python find` with `--managed-python`, so `~/.local/bin/python3` symlinks to the uv-managed binary instead of `/usr/bin/python3.14`
- 🐛 fix(firstboot): `syncopated-toolchains` exits non-zero when any sub-step fails, so the splash marks the toolchains step ✗ (failed) — previously the script always exited 0
- 🐛 fix(components): Fedora 44 `toolchain-runtimes` adds `ruby-build-rbenv`, `rust`, `patch`, `bzip2`, and the C build headers (`openssl-devel`, `libyaml-devel`, `zlib-ng-compat-devel`, `libffi-devel`, `readline-devel`, `gdbm-devel`, `ncurses-devel`) needed to compile Ruby from source

## [0.7.0] - 2026-10-29

### 🚀 Features

- ✨ feat(osbuild): add `b08x-path-fix-f44` intent with deterministic environment
- ✨ feat(components): add `gui-toolkit` component for Fedora 44 (GTK4, Qt5/Qt6, theming tools)
- ✨ feat(components): add `toolchain-runtimes` component for Fedora 44 (Ruby, rbenv, Node.js, uv, gcc, make)
- ✨ feat(firstboot): add `syncopated-path.sh` — deterministic 7-entry PATH via `/etc/profile.d/`
- ✨ feat(firstboot): add `rbenv.sh` — rbenv init for all login shells
- ✨ feat(firstboot): add `syncopated-toolchains` — rbenv Ruby 4.0.4, uv Python 3.14, pipx, Bun
- ✨ feat(firstboot): add `syncopated-user.conf` — `/etc/syncopated-user.conf` for deterministic `local.yml` user resolution
- ✨ feat(firstboot): integrate toolchain setup step into `syncopated-firstboot` splash

### 🛡️ Hardening

- 🛡️ assert(blueprint): PATH script safety — no Linuxbrew, oneAPI, or ad-hoc paths; `~/.local/bin` first
- 🛡️ assert(blueprint): `user.conf` matches first installer user; `syncopated-firstboot` calls `syncopated-toolchains`
- 🛡️ assert(intent): first user must have `uid: 1000` for deterministic `local.yml` resolution
- 🛡️ assert(components): no Linuxbrew/Homebrew packages allowed in any component

## [0.6.0] - 2026-10-16

### 🚀 Features

- ✨ feat(vagrant): add Fedora 44 minimal headless Vagrant box playbook (`playbooks/osbuild-fedora44-vagrant.yml`) and `frames/vagrant.toml`
- ✨ feat(osbuild): add `*.box` artifact recognition and copying in `image-builder-build.sh.j2` and `tasks/build.yml`
- ✨ feat(fedora44): support Fedora 44 workstation profiles and base components

## [0.5.0] - 2026-10-11

### 🚀 Features

- 🎉 feat: initial extraction of osbuild role, playbooks, and taxonomy tracker TUI
- Feat(composer_cli): integrate composer_cli role and playbooks as alternative image builder
- ✨ feat(rocky): enable CRB, Plus and RT repositories
- ✨ feat(firstboot): fullscreen bootstrap window, complete despite skipped steps
- ✨ feat(firstboot): run ansible-pull after dnf upgrade when configured
- ✨ feat(packages): verify package availability in package_tracker
- ✨ feat(rocky): add Rocky 10.2 workstation components playbook
- ✨ feat(rocky): add Rocky 10.2 Intel oneAPI workstation components playbook
- ✨ feat: print yadm dotfiles commands instead of running them
- ✨ feat(firstboot): download yadm when missing, still print clone commands
- ✨ feat(osbuild): add b08x/syncopated COPR to default sources
- Feat: add inxi, yadm, ydotool, and gitflow packages to rocky 10 base components
- ✨ feat: fold selection-extras into components and add syncopated COPR component
- ✨ feat(osbuild): add OpenSCAP profile components and compliant disk layout
- ✨ feat(osbuild): enable cockpit, open 9090, fix kickstart tests
- ✨ feat: add Rocky 10.2 NVIDIA OpenSCAP components ISO playbook
- ✨ feat: add JupyterLab packages to EL10 development component
- ✨ feat: add ocenaudio to EL10 syncopated component
- ✨ feat: add lld linker to base components
- ✨ feat(osbuild): check extra repositories before generating and building

### 🐛 Bug Fixes

- Fix(ansible.cfg): replace deprecated community.general.yaml callback with default and callback_result_format = yaml
- 🐛 fix(packages): add ruby-build-ruby so rbenv has CRuby definitions
- 🐛 fix(firstboot): start the bootstrap terminal in its own session
- 🐛 fix(osbuild): resolve syncopated COPR packages for EL 10 builds
- 🐛 fix: disable ocenaudio in EL10 syncopated components
- 🐛 fix(osbuild): align kickstart disk layout sizes with role defaults
- 🐛 fix(osbuild): stop stranding disk space in the auto kickstart layout
- 🐛 fix(osbuild): give NVIDIA workstation builds an 80 GiB /usr

### 🚜 Refactor

- ♻️ refactor(firstboot): split system and dotfiles setup, hand off yadm bootstrap
- ♻️ refactor(osbuild): move package lists into component files
- ♻️ refactor(playbooks): use component-based blueprints
- ♻️ refactor(osbuild): move selection-extras into components
- Refactor: update default osbuild extra packages formatting and disk partition sizes
- Refactor: increase minimum disk size and adjust partition size defaults in kickstart configuration
- ♻️ refactor(osbuild): size kickstart volumes by minimum, maximum and weight

### 📚 Documentation

- Docs(wiki): update 2026-10-03-135644 documentation for standalone repo extraction and package tracker TUI
- 📝 docs(skill): update syncopated skill for the standalone repo
- 📝 docs(readme): document package list layers and tracker side effects
- 📝 docs: document Intel oneAPI playbook and current component list
- 📝 docs(readme): clarify generate-only builds and wording
- 📝 docs(readme): expand syncopated skill section with examples
- 📝 docs(osbuild): document the component-based package layout
- 📝 docs(skills): update syncopated skill for component blueprints
- 📝 docs(goals): add goal records and parity test baselines
- 📝 docs(osbuild): document OpenSCAP profiles and compliant layout
- 📝 docs: add standalone workstation hardening goal definition

### 🧪 Testing

- 📸 test(osbuild): regenerate workstation component baselines

### ⚙️ Miscellaneous Tasks

- ➕ chore(packages): add perl-IPC-Cmd and perl-FindBin to System.base
- ➕ chore(packages): add source-build dependencies to System.base
- ➕ chore(packages): add google-chrome-stable to workstation builds
- ➕ chore(packages): add python3-rich to default workstation builds
- ➕ chore(packages): add python3-psutil to default workstation builds
- ➕ chore(packages): add VS Code (code) and its repo to workstation builds
- 🔧 chore: add git, gh, glab and libxkbfile-devel to Rocky components
- 🔥 chore(osbuild): remove generated .zread wiki
- 🔧 chore(packages): add package tracker and component tests
