# Single command interface for builds, tests, package tracking and controller
# setup. `just` lists the recipes. Playbook recipes run on one builder:
#
#   just iso fedora-44-workstation          # builder: tinybot
#   just host=gir bootc                     # or OSBUILD_HOST=gir just bootc
#
# Build recipes build inside the play (-e osbuild_only_generate=false), never
# prompt, and forward trailing arguments to ansible-playbook. The builder needs
# passwordless sudo for the connection user; `just check-host` tests it.

set shell := ["bash", "-euo", "pipefail", "-c"]
set positional-arguments := false

host := env("OSBUILD_HOST", "tinybot")
python := ".venv/bin/python"

# pytest starts ksvalidator and ansible-playbook as subprocesses; they come
# from .venv (`just setup`). Other recipes use the system tools, so a system
# ansible-lint never sees the .venv ansible CLI.

venv_path := "PATH=" + justfile_directory() / ".venv/bin" + ':"$PATH"'
out := "/var/tmp/osbuild-images"

# The image commit the playbooks compute (playbooks/*.yml `_git_commit`).

commit := `git describe --always --abbrev=7 --dirty --exclude "*"`

# Shell helpers for the `shell()` calls below. They run at evaluation time, so
# `just --dry-run` shows resolved intent files and artifact names.

[private]
_intent_sh := '''
resolve() {
  if [ -f "$1" ]; then printf '%s\n' "$1"
  elif [ -f "profiles/$1.yml" ]; then printf '%s\n' "profiles/$1.yml"
  elif [ -f "profiles/examples/$1.yml" ]; then printf '%s\n' "profiles/examples/$1.yml"
  else return 1
  fi
}
list_intents() {
  local f
  for f in profiles/*.yml; do
    [ -f "$f" ] && printf '%-64s local\n' "$(basename "$f" .yml)"
  done
  for f in profiles/examples/*.yml; do
    [ -f "$f" ] && printf '%-64s example\n' "$(basename "$f" .yml)"
  done
}
intent_name() {
  python3 -c 'import sys, yaml; print(yaml.safe_load(open(sys.argv[1]))["intent"]["name"])' "$1"
}
'''
[private]
_resolve_sh := _intent_sh + '''
resolve "$1" || {
  printf 'unknown intent: %s\navailable intents:\n' "$1" >&2
  list_intents >&2
  exit 1
}
'''

# Artifact prefix: intent.name for an intent, otherwise the argument itself.

[private]
_name_sh := _intent_sh + '''
if f=$(resolve "$1"); then intent_name "$f"; else printf '%s\n' "$1"; fi
'''

[private]
default:
    @{{ just_executable() }} --justfile {{ justfile() }} --list

# ── build ────────────────────────────────────────────────────────────────────

# Installer ISO from an intent (path, profiles/<n>.yml or profiles/examples/<n>.yml)
[group('build')]
iso intent *args:
    ansible-playbook playbooks/build.yml --limit {{ host }} -e @{{ shell(_resolve_sh, intent) }} -e osbuild_only_generate=false {{ args }}

# bootc container image (playbooks/osbuild.yml defaults)
[group('build')]
bootc *args:
    ansible-playbook playbooks/osbuild.yml --limit {{ host }} {{ args }}

# qcow2 VM disk image from playbooks/osbuild.yml
[group('build')]
qcow2 *args:
    ansible-playbook playbooks/osbuild.yml --limit {{ host }} -e osbuild_build_bootc=false -e osbuild_image_type=qcow2 -e osbuild_only_generate=false {{ args }}

# Rocky Linux 10.2 CUDA container, loaded into the builder's podman store
[group('build')]
cuda-container *args:
    ansible-playbook playbooks/osbuild-rocky-cuda-container.yml --limit {{ host }} -e osbuild_only_generate=false {{ args }}
    ssh -o BatchMode=yes {{ host }} 'podman load -i {{ out }}/rocky-10-2-cuda-container-{{ commit }}.tar | sed -n "s/^Loaded image: //p" | xargs -r -I{} podman tag {} localhost/rocky-10-2-cuda-container:{{ commit }} && podman image ls localhost/rocky-10-2-cuda-container'

# Fedora 44 minimal headless Vagrant box
[group('build')]
vagrant *args:
    ansible-playbook playbooks/osbuild-fedora44-vagrant.yml --limit {{ host }} -e osbuild_only_generate=false {{ args }}

# Add the newest fetched Vagrant box as syncopated/fedora44-minimal
[group('build')]
vagrant-add: (fetch "fedora-44-vagrant-minimal")
    RBENV_VERSION=system vagrant box add --force --name syncopated/fedora44-minimal "$(ls -t dist/fedora-44-vagrant-minimal-*.box | head -n1)"

# List intents in profiles/ (local) and profiles/examples/ (example)
[group('build')]
intents:
    @{{ _intent_sh }} list_intents

# Copy <name>-* artifacts from the builder to ./dist/ (intent or artifact prefix)
[group('build')]
fetch target:
    mkdir -p dist
    rsync -av --progress '{{ host }}:{{ out }}/{{ shell(_name_sh, target) }}-*' dist/

# Check SSH, passwordless sudo and image-builder on the builder
[group('build')]
[script('bash')]
check-host:
    set -euo pipefail
    run() { ssh -o BatchMode=yes -o ConnectTimeout=10 {{ host }} "$@" </dev/null >/dev/null 2>&1; }
    check() {
      local name=$1; shift
      if run "$@"; then echo "check-host: $name ok"
      else echo "check-host: $name failed on {{ host }}" >&2; exit 1
      fi
    }
    check ssh true
    check sudo sudo -n true
    check image-builder command -v image-builder

# Live build progress viewer; run in another terminal while a build recipe runs
[group('build')]
watch *args:
    bundle exec bin/osbuild-progress {{ host }} {{ args }}

[private]
_resolve intent:
    @echo {{ shell(_resolve_sh, intent) }}

[private]
_intent-name target:
    @echo {{ shell(_name_sh, target) }}

# ── test ─────────────────────────────────────────────────────────────────────

# ansible-lint, rubocop, shellcheck and intent schema validation
[group('test')]
lint: _shellcheck validate-intents
    ansible-lint
    bundle exec rubocop

# Validate profiles/examples/*.yml against schema/intent.schema.json
[group('test')]
[script('.venv/bin/python')]
validate-intents:
    import glob, sys
    import jsonschema, yaml

    # The schema describes the mapping under the file's single `intent` key.
    schema = yaml.safe_load(open("schema/intent.schema.json"))
    for path in sorted(glob.glob("profiles/examples/*.yml")):
        try:
            jsonschema.validate((yaml.safe_load(open(path)) or {}).get("intent"), schema)
        except jsonschema.ValidationError as err:
            sys.exit(f"validate-intents: {path}: {err.message}")
        print(f"validate-intents: {path} ok")

[private]
[script('bash')]
_shellcheck:
    set -euo pipefail
    git ls-files -z | while IFS= read -r -d '' f; do
      case "$f" in *.j2) continue ;; esac
      [ -f "$f" ] || continue
      if head -n1 "$f" | grep -qE '^#!.*\b(ba)?sh\b'; then printf '%s\0' "$f"; fi
    done | xargs -0 shellcheck

# pytest suite
[group('test')]
test-py:
    {{ venv_path }} {{ python }} -m pytest tests/

# Role BATS tests
[group('test')]
test-bats:
    bats -r roles/osbuild/tests/

# Role validation playbooks (roles/osbuild/tests/validate_*.yml)
[group('test')]
[script('bash')]
test-role:
    set -euo pipefail
    for f in roles/osbuild/tests/validate_*.yml; do
      extra=()
      if [[ $f == *kickstart* ]] && ks=$(command -v ksvalidator || command -v .venv/bin/ksvalidator); then extra=(-e "ksvalidator=$ks"); fi
      ansible-playbook -i roles/osbuild/tests/inventory "$f" "${extra[@]}"
    done

# RSpec suite
[group('test')]
test-ruby:
    bundle exec rspec

# Cucumber features
[group('test')]
test-features:
    bundle exec cucumber

# All test suites
[group('test')]
test: test-py test-bats test-role test-ruby test-features

# CI lint stage: lint, Justfile format and recipe list
[group('test')]
ci-lint: lint _check-list
    {{ just_executable() }} --justfile {{ justfile() }} --fmt --check --unstable

# CI test stage
[group('test')]
ci-test: test

# Manifest tests against the installed image-builder (not in ci-test)
[group('test')]
test-manifest:
    {{ venv_path }} SYNCOPATED_MANIFEST_TESTS=1 {{ python }} -m pytest tests/test_manifest.py

# Install the ISO into a VM (not in ci-test)
[group('test')]
test-vm iso:
    {{ venv_path }} SYNCOPATED_VM_ISO={{ iso }} {{ python }} -m pytest tests/test_vm_install.py -s

# Mutation testing (not in ci-test)
[group('test')]
mutant:
    bundle exec mutant run

[private]
[script('bash')]
_check-list:
    set -euo pipefail
    have=" $({{ just_executable() }} --justfile {{ justfile() }} --summary) "
    for r in iso bootc qcow2 cuda-container vagrant vagrant-add intents fetch check-host watch \
             lint validate-intents test-py test-bats test-role test-ruby test-features test \
             ci-lint ci-test test-manifest test-vm mutant \
             pkg pkg-tui pkg-search pkg-verify pkg-verify-all setup doctor; do
      [[ $have == *" $r "* ]] || { echo "check-list: missing recipe $r" >&2; exit 1; }
    done
    if [[ $have == *composer* ]]; then echo "check-list: composer recipe present" >&2; exit 1; fi
    echo "check-list: ok"

# ── pkg ──────────────────────────────────────────────────────────────────────

# scripts/package_tracker.py with any arguments
[group('pkg')]
pkg *args:
    {{ python }} scripts/package_tracker.py {{ args }}

# Package tracker TUI
[group('pkg')]
pkg-tui:
    {{ python }} scripts/package_tracker.py tui

# Search packages across targets
[group('pkg')]
pkg-search name:
    {{ python }} scripts/package_tracker.py search {{ name }}

# Verify a target's components against its repos (target: rocky/10[/x86_64])
[group('pkg')]
pkg-verify target component="":
    {{ python }} scripts/package_tracker.py verify --target {{ if target =~ '/x86_64$' { target } else { target + "/x86_64" } }} {{ component }}

# Verify every target; exits 1 if any fails (not in ci-test)
[group('pkg')]
[script('bash')]
pkg-verify-all:
    set -uo pipefail
    failed=()
    for t in almalinux/10 fedora/43 fedora/44 rocky/10 rocky/9; do
      {{ python }} scripts/package_tracker.py verify --target "$t/x86_64" || failed+=("$t")
    done
    if ((${#failed[@]})); then echo "pkg-verify-all: failed: ${failed[*]}" >&2; exit 1; fi

# ── setup ────────────────────────────────────────────────────────────────────

# Controller dependencies: .venv, pip, galaxy collections, bundle (no sudo)
[group('setup')]
[script('bash')]
setup:
    set -euo pipefail
    [ -d .venv ] || python3 -m venv .venv
    # uv-created environments ship without pip.
    {{ python }} -m pip --version >/dev/null 2>&1 || {{ python }} -m ensurepip --upgrade >/dev/null
    {{ python }} -m pip install --quiet -r requirements.txt
    .venv/bin/ansible-galaxy collection install -r requirements.yml
    want=$(cat .ruby-version)
    have=$(ruby -e 'print RUBY_VERSION' 2>/dev/null || echo none)
    if [ "$have" != "$want" ]; then
      echo "setup: ruby $have does not match .ruby-version ($want); install Ruby via ~/.config/yadm/bootstrap.d" >&2
      exit 1
    fi
    bundle install

# Report external tools found or missing (changes nothing)
[group('setup')]
[script('bash')]
doctor:
    for t in bats shellcheck ansible-lint rsync ssh vagrant ksvalidator; do
      if p=$(command -v "$t"); then printf 'found   %-13s %s\n' "$t" "$p"
      else printf 'missing %s\n' "$t"
      fi
    done
