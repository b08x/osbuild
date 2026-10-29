#!/usr/bin/env bash
# Ansible managed
# Build b08x-f44 (fedora-44 minimal-installer x86_64).
# Written by the osbuild role in generate-only mode (osbuild_only_generate: true).
# Runs the same image-builder command as tasks/build.yml, then copies the
# newest image to b08x-f44-a56e128-dirty.iso.
#
#   bash /var/tmp/osbuild-images/build-b08x-f44.sh
#
# This script, the blueprint and the image are mode 0644
# (osbuild_output_mode: 0644, or 0600 when remote logging embeds the client key).
set -euo pipefail
cd "$(dirname "$(readlink -f "$0")")"

stamp=$(mktemp)
trap 'rm -f "$stamp"' EXIT

# Pre-flight: depsolve aborts when any --extra-repo has a repomd.xml that lists
# a file the server does not serve (an interrupted publish upstream). Check
# every file repomd.xml lists before the build starts, and fail with the repo
# name. SKIP_REPO_PREFLIGHT=1 skips the check.
extra_repos=(
  https://mirror.cs.princeton.edu/pub/mirrors/fedora/linux/updates/44/Everything/x86_64/
  http://download1.rpmfusion.org/free/fedora/releases/44/Everything/x86_64/os/
  http://download1.rpmfusion.org/free/fedora/updates/44/x86_64/
  http://download1.rpmfusion.org/nonfree/fedora/releases/44/Everything/x86_64/os/
  http://download1.rpmfusion.org/nonfree/fedora/updates/44/x86_64/
  http://dl.google.com/linux/chrome/rpm/stable/x86_64
  https://packages.microsoft.com/yumrepos/vscode
  https://download.copr.fedorainfracloud.org/results/b08x/syncopated/fedora-44-x86_64/
  https://developer.download.nvidia.com/compute/cuda/repos/fedora44/x86_64
  https://nvidia.github.io/libnvidia-container/stable/rpm/x86_64
)

repo_preflight() {
  local base repomd loc bad=0
  for base in "${extra_repos[@]}"; do
    case $base in
      *\?*) echo "preflight: $base: metalink, not checked"; continue ;;
    esac
    base=${base%/}
    if ! repomd=$(curl -fsL --retry 3 --retry-delay 2 --max-time 60 "$base/repodata/repomd.xml"); then
      echo "preflight: $base: repodata/repomd.xml is not downloadable" >&2
      bad=1
      continue
    fi
    while IFS= read -r loc; do
      if ! curl -fsL --retry 3 --retry-delay 2 --max-time 60 -o /dev/null -r 0-0 "$base/$loc"; then
        echo "preflight: $base: repomd.xml lists $loc but the server does not serve it" >&2
        bad=1
      fi
    done < <(printf '%s\n' "$repomd" | grep -o '<location href="[^"]*"' | sed 's/^<location href="//; s/"$//')
  done
  return "$bad"
}

if [ "${SKIP_REPO_PREFLIGHT:-0}" != 1 ]; then
  echo "Pre-flight: checking 9 extra repositories"
  if ! repo_preflight; then
    echo "A repository is inconsistent or unreachable; the depsolve would fail. Retry later, or SKIP_REPO_PREFLIGHT=1 to build anyway." >&2
    exit 1
  fi
fi

sudo image-builder build minimal-installer \
  --distro fedora-44 \
  --arch x86_64 \
  --blueprint b08x-f44.toml \
  --extra-repo https://mirror.cs.princeton.edu/pub/mirrors/fedora/linux/updates/44/Everything/x86_64/ \
  --extra-repo http://download1.rpmfusion.org/free/fedora/releases/44/Everything/x86_64/os/ \
  --extra-repo http://download1.rpmfusion.org/free/fedora/updates/44/x86_64/ \
  --extra-repo http://download1.rpmfusion.org/nonfree/fedora/releases/44/Everything/x86_64/os/ \
  --extra-repo http://download1.rpmfusion.org/nonfree/fedora/updates/44/x86_64/ \
  --extra-repo http://dl.google.com/linux/chrome/rpm/stable/x86_64 \
  --extra-repo https://packages.microsoft.com/yumrepos/vscode \
  --extra-repo https://download.copr.fedorainfracloud.org/results/b08x/syncopated/fedora-44-x86_64/ \
  --extra-repo https://developer.download.nvidia.com/compute/cuda/repos/fedora44/x86_64 \
  --extra-repo https://nvidia.github.io/libnvidia-container/stable/rpm/x86_64 \
  --with-metrics --verbose

image=$(find . -maxdepth 2 -type f \( -name '*.iso' -o -name '*.qcow2' -o -name '*.img' -o -name '*.tar' \) \
  -newer "$stamp" -printf '%T@ %p\n' | sort -rn | head -n1 | cut -d' ' -f2-)
if [ -z "$image" ]; then
  echo "image-builder finished but no new image was found under $PWD" >&2
  exit 1
fi
sudo cp "$image" b08x-f44-a56e128-dirty.iso
sudo chown "$(id -u):$(id -g)" b08x-f44-a56e128-dirty.iso
chmod 0644 b08x-f44-a56e128-dirty.iso
ls -lh b08x-f44-a56e128-dirty.iso
cp b08x-f44-a56e128-dirty.iso ~/osbuild
