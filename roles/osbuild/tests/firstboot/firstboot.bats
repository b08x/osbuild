#!/usr/bin/env bats
# Tests for roles/osbuild/files/firstboot/ — the two-stage firstboot suite
# (ADR-1/ADR-2 of goals/two-stage-firstboot/goal.md; fact references from the
# prior suites are kept where a behavior is unchanged).
#
# Every test runs with a curated PATH: a per-test bin/ holding the selected
# stubs, then a symlink farm of /usr/bin without the stubbed commands. This
# lets a test remove gum or yadm even when the host has them installed.
#
# Marker seams used here: SYNCOPATED_FIRSTBOOT_MACHINE_MARKER (machine pull
# marker; exported as "$HOME/.initial-firstboot", mirroring the phase-4
# home-based production default — /root is deliberately never involved) and
# SYNCOPATED_STAGE2_MARKER (per-user stage-2 marker).

STUBBED="git yadm curl gum sudo systemctl nm-online dnf ansible-pull xdg-terminal-exec ptyxis kgx gnome-terminal kitty foot alacritty xterm"

setup_file() {
  export SYS_BIN="$BATS_FILE_TMPDIR/sys"
  mkdir -p "$SYS_BIN"
  local f name
  for f in /usr/bin/*; do
    name=${f##*/}
    [[ " $STUBBED " == *" $name "* ]] && continue
    ln -s "$f" "$SYS_BIN/$name"
  done
}

setup() {
  ROLE_DIR="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  SCRIPT="$ROLE_DIR/files/firstboot/syncopated-firstboot"
  LAUNCHER="$ROLE_DIR/files/firstboot/syncopated-firstboot-launcher"
  PROFILE_HOOK="$ROLE_DIR/files/firstboot/syncopated-firstboot.sh"
  DOTS=https://github.com/b08x/dots.git

  export STUB_DIR="$BATS_TEST_DIRNAME/stubs"
  export STUB_LOG="$BATS_TEST_TMPDIR/stub.log"
  export GUM_QUEUE="$BATS_TEST_TMPDIR/gum.queue"
  export CURL_QUEUE="$BATS_TEST_TMPDIR/curl.queue"
  : >"$STUB_LOG"
  : >"$GUM_QUEUE"
  : >"$CURL_QUEUE"

  export HOME="$BATS_TEST_TMPDIR/home"
  export XDG_STATE_HOME="$HOME/.local/state"
  export XDG_RUNTIME_DIR="$BATS_TEST_TMPDIR/run"
  mkdir -p "$HOME" "$XDG_RUNTIME_DIR"
  LEGACY_MARKER="$XDG_STATE_HOME/syncopated/firstboot.done"
  STAGE2_MARKER="$XDG_STATE_HOME/syncopated/firstboot-stage2.done"
  # Production default is HOME-based (phase-4 amendment): run the seam against
  # the sandboxed HOME so the tests exercise the real resolution, never /root.
  export SYNCOPATED_FIRSTBOOT_MACHINE_MARKER="$HOME/.initial-firstboot"
  unset SYNCOPATED_STAGE2_MARKER

  export SYNCOPATED_OS_RELEASE="$BATS_TEST_TMPDIR/os-release"
  printf '%s\n' 'NAME="Test OS"' 'VERSION_ID="9.9"' 'ID=testos' >"$SYNCOPATED_OS_RELEASE"
  export SYNCOPATED_NO_ANIM=1
  export SYNCOPATED_CHECK_TOOLS="git gum not-a-real-tool"
  unset SYNCOPATED_DOTFILES_URL SYNCOPATED_YADM_URL
  unset WAYLAND_DISPLAY DISPLAY
  unset SUDO_RC SYSTEMCTL_DM_UNITS SYSTEMCTL_DEFAULT DNF_RC DNF_UPDATES ANSIBLE_PULL_RC SYNCOPATED_ANSIBLE_PULL_CONF
  unset YADM_CLONE_RC YADM_BOOTSTRAP_RC YADM_RC_QUEUE

  BIN="$BATS_TEST_TMPDIR/bin"
  mkdir -p "$BIN"
  use_stubs git yadm curl gum sudo systemctl nm-online dnf
  export PATH="$BIN:$SYS_BIN"
}

use_stubs() {
  local name
  for name in "$@"; do ln -sf "$STUB_DIR/$name" "$BIN/$name"; done
}

use_terminal() {
  ln -sf "$STUB_DIR/fake-terminal" "$BIN/$1"
}

answers() {
  printf '%s\n' "$@" >"$GUM_QUEUE"
}

logged() {
  grep -qxF -- "$1" "$STUB_LOG"
}

# printed LINE : the output holds LINE, indented by two spaces, on its own.
printed() {
  grep -qxF -- "  $1" <<<"$output"
}

machine_marked() {
  printf '%s\n' "${1:-2026-01-01T00:00:00+00:00}" >"$SYNCOPATED_FIRSTBOOT_MACHINE_MARKER"
}

touch_stage2() {
  mkdir -p "${STAGE2_MARKER%/*}"
  : >"$STAGE2_MARKER"
}

# --- fact 6: runtime os-release banner -------------------------------------

@test "fact 6: banner shows NAME and VERSION_ID from os-release (gum)" {
  run "$SCRIPT" </dev/null
  [ "$status" -eq 0 ]
  [[ $output == *"Test OS 9.9"* ]]
}

@test "fact 6: banner shows NAME and VERSION_ID from os-release (plain)" {
  rm "$BIN/gum"
  run "$SCRIPT" </dev/null
  [ "$status" -eq 0 ]
  [[ $output == *"Test OS 9.9"* ]]
}

@test "fact 6: script and launcher contain no distro names" {
  run grep -niE 'rocky|alma|fedora|rhel|epel|centos|ubuntu|debian' "$SCRIPT" "$LAUNCHER"
  [ "$status" -eq 1 ]
}

# --- fact 7: splash content (non-animated parts) --------------------------

@test "fact 7: splash prints logo, double-border banner and the stage-1 step list" {
  run "$SCRIPT" </dev/null
  [ "$status" -eq 0 ]
  grep -q -- '--border double' "$STUB_LOG"
  for step in System update verify_pull_marker target; do
    [[ $output == *"$step"* ]]
  done
  grep -q -- '"+(tt)>.' <<<"$output"
  [[ $output != *'press enter to begin'* ]]
}

# --- stage argument and mode detection ------------------------------------

@test "stage argument: --stage 1 runs the system steps and no yadm offer" {
  run "$SCRIPT" --stage 1 </dev/null
  [ "$status" -eq 0 ]
  grep -q '^dnf -y upgrade --refresh' "$STUB_LOG"
  ! grep -qE '^gum choose' "$STUB_LOG"
  [ ! -e "$STAGE2_MARKER" ]
  [ ! -e "$LEGACY_MARKER" ]
}

@test "stage argument: -1 and -2 are accepted as shorthands" {
  run "$SCRIPT" -1 </dev/null
  [ "$status" -eq 0 ]
  grep -q '^dnf -y upgrade --refresh' "$STUB_LOG"

  : >"$STUB_LOG"
  answers "Skip for this machine"
  run "$SCRIPT" -2 </dev/null
  [ "$status" -eq 2 ]
  grep -q "declined" "$STAGE2_MARKER"
}

@test "stage argument: --stage=2 form is accepted" {
  answers "Skip for this machine"
  run "$SCRIPT" --stage=2 </dev/null
  [ "$status" -eq 2 ]
  [ -e "$STAGE2_MARKER" ]
}

@test "stage argument: an invalid stage value fails with a usage message" {
  run "$SCRIPT" --stage 3 </dev/null
  [ "$status" -eq 1 ]
  [[ $output == *"invalid stage: 3"* ]]
}

@test "detection: bare console run without the machine marker picks stage 1" {
  run "$SCRIPT" </dev/null
  [ "$status" -eq 0 ]
  grep -q '^dnf -y upgrade --refresh' "$STUB_LOG"
  [ ! -e "$STAGE2_MARKER" ]
}

@test "detection: bare graphical run without a stage-2 marker picks stage 2" {
  export WAYLAND_DISPLAY=wayland-0
  answers "Skip for this machine"
  run "$SCRIPT" </dev/null
  [ "$status" -eq 2 ]
  grep -q "declined" "$STAGE2_MARKER"
}

@test "detection: bare console run with the machine marker shows the summary" {
  machine_marked
  run "$SCRIPT" </dev/null
  [ "$status" -eq 0 ]
  [[ $output == *"Stage 1 (system convergence) completed before (2026-01-01T00:00:00+00:00)"* ]]
  printed "yadm clone --bootstrap $DOTS"
  ! grep -qE '^sudo |^dnf ' "$STUB_LOG"
}

@test "detection: bare graphical run with a stage-2 marker shows the summary" {
  export WAYLAND_DISPLAY=wayland-0
  mkdir -p "${STAGE2_MARKER%/*}"
  printf '2026-01-02T00:00:00+00:00\n' >"$STAGE2_MARKER"
  run "$SCRIPT" </dev/null
  [ "$status" -eq 0 ]
  [[ $output == *"Stage 2 (dotfiles) completed before (2026-01-02T00:00:00+00:00)"* ]]
  ! grep -qE '^(dnf|yadm) ' "$STUB_LOG"
}

@test "detection: legacy firstboot.done counts as stage-2 done" {
  export WAYLAND_DISPLAY=wayland-0
  mkdir -p "${LEGACY_MARKER%/*}"
  printf '2026-01-03T00:00:00+00:00\n' >"$LEGACY_MARKER"
  run "$SCRIPT" </dev/null
  [ "$status" -eq 0 ]
  [[ $output == *"Stage 2 (dotfiles) completed before (2026-01-03T00:00:00+00:00)"* ]]
  ! grep -qE '^gum choose' "$STUB_LOG"
}

# --- regression (phase-4 amendment): home-based machine marker ------------

@test "regression: the machine marker default lives in HOME, never /root" {
  # The marker moved out of /root (0550 root:root on stock Fedora): the pin is
  # that no firstboot surface may reference a /root path, and both the splash
  # and the tty1 hook must resolve the seam to the home-based default.
  run grep -n '/root/' "$SCRIPT" "$PROFILE_HOOK" "$LAUNCHER"
  [ "$status" -eq 1 ]
  grep -q -- 'SYNCOPATED_FIRSTBOOT_MACHINE_MARKER:-${HOME' "$SCRIPT"
  grep -q -- '.initial-firstboot' "$PROFILE_HOOK"
}

@test "regression: a non-root user sees the home marker even when /root is unsearchable" {
  # Phase-4 amendment pins the Hardener's catch: with the marker under an
  # unsearchable /root the console user could never test -f it and stage 1
  # would re-fire at every login on a converged machine. The home-based
  # default must be reachable plain (no sudo, not the seam override).
  unset SYNCOPATED_FIRSTBOOT_MACHINE_MARKER
  printf '2026-01-06T00:00:00+00:00\n' >"$HOME/.initial-firstboot"
  run "$SCRIPT" --stage 1 </dev/null
  [ "$status" -eq 0 ]
  [[ $output == *"completed before (2026-01-06T00:00:00+00:00)"* ]]
  ! grep -qE 'sudo (test|cat)' "$STUB_LOG"
}

@test "regression: bare run shows the home-marker summary without sudo" {
  unset SYNCOPATED_FIRSTBOOT_MACHINE_MARKER
  printf '2026-01-06T00:00:00+00:00\n' >"$HOME/.initial-firstboot"
  run "$SCRIPT" </dev/null
  [ "$status" -eq 0 ]
  [[ $output == *"Stage 1 (system convergence) completed before (2026-01-06T00:00:00+00:00)"* ]]
  ! grep -q '^sudo ' "$STUB_LOG"
}

@test "regression: the profile hook falls silent on the default home-based marker" {
  profile_mock_bin
  profile_tty "/dev/tty1"
  unset SYNCOPATED_FIRSTBOOT_MACHINE_MARKER
  printf '2026-01-07T00:00:00+00:00\n' >"$HOME/.initial-firstboot"
  export SYNCOPATED_FIRSTBOOT_BIN="$BATS_TEST_TMPDIR/bin/syncopated-firstboot"
  run bash -i -c "PATH='$BIN:$SYS_BIN'; unset SSH_CONNECTION SSH_TTY SSH_CLIENT; source '$PROFILE_HOOK'"
  [ "$status" -eq 0 ]
  ! logged "FIRSTBOOT_TRIGGERED"
}

# --- stage 1: system convergence --------------------------------------------

@test "stage 1 runs the update, the toolchains and the target step in order" {
  SYSTEMCTL_DM_UNITS="gdm.service" run "$SCRIPT" --stage 1 </dev/null
  [ "$status" -eq 0 ]
  [[ $output == *"update (ok)"*"target (ok)"* ]]
  [ "$(grep -n -m1 '^dnf -y upgrade --refresh' "$STUB_LOG" | cut -d: -f1)" -lt "$(grep -n -m1 '^sudo systemctl set-default' "$STUB_LOG" | cut -d: -f1)" ]
}

@test "stage 1 on an already converged machine re-runs and reports the timestamp" {
  machine_marked
  run "$SCRIPT" --stage 1 </dev/null
  [ "$status" -eq 0 ]
  [[ $output == *"completed before (2026-01-01T00:00:00+00:00)"* ]]
  grep -q '^dnf -y upgrade --refresh' "$STUB_LOG"
}

@test "stage 1 never writes a stage-2 marker" {
  run "$SCRIPT" --stage 1 </dev/null
  [ "$status" -eq 0 ]
  [ ! -e "$STAGE2_MARKER" ]
  [ ! -e "$LEGACY_MARKER" ]
}

# --- fact 17: graphical.target --------------------------------------------

@test "fact 17: graphical.target is set with sudo when a display manager exists" {
  export SYSTEMCTL_DM_UNITS="gdm.service"
  run "$SCRIPT" --stage 1 </dev/null
  [ "$status" -eq 0 ]
  logged "sudo systemctl set-default graphical.target"
  [ "$(grep -c '^sudo systemctl ' "$STUB_LOG")" -eq 1 ]
}

@test "fact 17: no display manager means no system change" {
  run "$SCRIPT" --stage 1 </dev/null
  [ "$status" -eq 0 ]
  ! grep -q '^sudo systemctl ' "$STUB_LOG"
  ! grep -q 'set-default' "$STUB_LOG"
}

@test "fact 17: already graphical.target means no system change" {
  export SYSTEMCTL_DM_UNITS="sddm.service" SYSTEMCTL_DEFAULT="graphical.target"
  run "$SCRIPT" --stage 1 </dev/null
  [ "$status" -eq 0 ]
  ! grep -q '^sudo systemctl ' "$STUB_LOG"
}

@test "fact 17: a sudo failure is reported and does not fail the run" {
  export SYSTEMCTL_DM_UNITS="lightdm.service" SUDO_RC=1
  run "$SCRIPT" --stage 1 </dev/null
  [ "$status" -eq 0 ]
  [[ $output == *"graphical.target"* ]]
  [ ! -e "$STAGE2_MARKER" ]
}

@test "graphical transition: choosing Start graphical desktop runs sudo systemctl isolate graphical.target" {
  export SYSTEMCTL_DM_UNITS="gdm.service"
  answers "Start graphical desktop"
  run "$SCRIPT" --stage 1 </dev/null
  [ "$status" -eq 0 ]
  logged "sudo systemctl set-default graphical.target"
  logged "sudo systemctl isolate graphical.target"
  [ ! -e "$STAGE2_MARKER" ]
}

@test "graphical transition: choosing Stay in console does not isolate graphical.target" {
  export SYSTEMCTL_DM_UNITS="gdm.service"
  answers "Stay in console"
  run "$SCRIPT" --stage 1 </dev/null
  [ "$status" -eq 0 ]
  logged "sudo systemctl set-default graphical.target"
  ! logged "sudo systemctl isolate graphical.target"
}

# --- fact 24: system update and reboot offer -----------------------------

@test "fact 24: dnf upgrade runs with sudo before the report" {
  run "$SCRIPT" --stage 1 </dev/null
  [ "$status" -eq 0 ]
  logged "sudo dnf -y upgrade --refresh"
  logged "dnf -y upgrade --refresh"
  [[ $output == *"System is up to date"*"Stage 1 complete"* ]]
}

@test "fact 24: nothing to update means no reboot prompt" {
  run "$SCRIPT" --stage 1 </dev/null
  [ "$status" -eq 0 ]
  ! grep -q 'Reboot now' "$STUB_LOG"
  [ ! -e "$STAGE2_MARKER" ]
}

@test "fact 24: installed updates offer a reboot; Reboot now reboots without any marker" {
  export DNF_UPDATES=1
  answers "Reboot now"
  run "$SCRIPT" --stage 1 </dev/null
  [ "$status" -eq 0 ]
  logged "sudo systemctl reboot"
  [[ $output != *"yadm clone"* ]]
  [ ! -e "$STAGE2_MARKER" ]
}

@test "fact 24: Continue setup after updates continues to the stage-1 completion" {
  export DNF_UPDATES=1
  answers "Continue setup"
  run "$SCRIPT" --stage 1 </dev/null
  [ "$status" -eq 0 ]
  ! logged "sudo systemctl reboot"
  [[ $output == *"Stage 1 complete"* ]]
  [ ! -e "$STAGE2_MARKER" ]
}

@test "fact 24: reboot offer works with plain prompts" {
  rm "$BIN/gum"
  export DNF_UPDATES=1
  run "$SCRIPT" --stage 1 <<<"1"
  [ "$status" -eq 0 ]
  logged "sudo systemctl reboot"
}

@test "fact 24: a failed update is reported and setup continues" {
  export DNF_RC=1
  run "$SCRIPT" --stage 1 </dev/null
  [ "$status" -eq 0 ]
  [[ $output == *"update (failed)"* ]]
  ! grep -q 'Reboot now' "$STUB_LOG"
}

@test "fact 24: no dnf means the update step is skipped" {
  rm "$BIN/dnf"
  run "$SCRIPT" --stage 1 </dev/null
  [ "$status" -eq 0 ]
  ! grep -q 'dnf' "$STUB_LOG"
  [[ $output == *"update (skipped)"* ]]
}

# --- fact 19: tool report --------------------------------------------------

@test "fact 19: stage 1 lists ready and missing tools without failing" {
  run "$SCRIPT" --stage 1 </dev/null
  [ "$status" -eq 0 ]
  [[ $output == *"ready"*"git"* ]]
  [[ $output == *"missing"*"not-a-real-tool"* ]]
}

# --- verify_pull_marker ----------------------------------------------------

ansible_pull_conf() {
  export SYNCOPATED_ANSIBLE_PULL_CONF="$BATS_TEST_TMPDIR/ansible-pull.conf"
  printf '%s\n' "ANSIBLE_PULL_REPO=${1-https://example.com/pull.git}" "ANSIBLE_PULL_ARGS=(${2-'-i' 'localhost,' 'local.yml'})" \
    >"$SYNCOPATED_ANSIBLE_PULL_CONF"
}

@test "ansible-pull: no configuration file means no ansible_pull step" {
  use_stubs ansible-pull
  export SYNCOPATED_ANSIBLE_PULL_CONF="$BATS_TEST_TMPDIR/missing.conf"
  run "$SCRIPT" --stage 1 </dev/null
  [ "$status" -eq 0 ]
  ! grep -q '^ansible-pull' "$STUB_LOG"
  [[ $output != *ansible_pull* ]]
}

@test "ansible-pull: runs with sudo after dnf upgrade" {
  use_stubs ansible-pull
  ansible_pull_conf
  run "$SCRIPT" --stage 1 </dev/null
  [ "$status" -eq 0 ]
  logged "sudo ansible-pull -U https://example.com/pull.git -i localhost, local.yml"
  [[ $output == *"ansible_pull (ok)"* ]]
  [ "$(grep -n -m1 '^sudo dnf ' "$STUB_LOG" | cut -d: -f1)" -lt "$(grep -n -m1 '^sudo ansible-pull ' "$STUB_LOG" | cut -d: -f1)" ]
}

@test "ansible-pull: a failure is reported and setup continues" {
  use_stubs ansible-pull
  ansible_pull_conf
  export ANSIBLE_PULL_RC=3
  run "$SCRIPT" --stage 1 </dev/null
  [ "$status" -eq 0 ]
  [[ $output == *"ansible-pull failed (exit 3)"* ]]
  [[ $output == *"ansible_pull (failed)"* ]]
}

@test "ansible-pull: empty arguments skip the step" {
  use_stubs ansible-pull
  ansible_pull_conf https://example.com/pull.git ""
  run "$SCRIPT" --stage 1 </dev/null
  [ "$status" -eq 0 ]
  ! grep -q '^ansible-pull' "$STUB_LOG"
  [[ $output == *"ansible_pull (skipped)"* ]]
}

@test "ansible-pull: a missing ansible-pull command skips the step" {
  ansible_pull_conf
  run "$SCRIPT" --stage 1 </dev/null
  [ "$status" -eq 0 ]
  [[ $output == *"ansible-pull not found"* ]]
  [[ $output == *"ansible_pull (skipped)"* ]]
}

@test "verify_pull_marker: a successful pull with the machine marker present is ok" {
  use_stubs ansible-pull
  ansible_pull_conf
  machine_marked
  run "$SCRIPT" --stage 1 </dev/null
  [ "$status" -eq 0 ]
  [[ $output == *"verify_pull_marker (ok)"* ]]
  [[ $output == *"Pull marker present:"* ]]
}

@test "verify_pull_marker: a successful pull without the machine marker warns and continues" {
  use_stubs ansible-pull
  ansible_pull_conf
  run "$SCRIPT" --stage 1 </dev/null
  [ "$status" -eq 0 ]
  [[ $output == *"verify_pull_marker (ok)"* ]]
  [[ $output == *"missing (partial tag run?)"* ]]
}

@test "verify_pull_marker: without a successful pull the step is skipped" {
  run "$SCRIPT" --stage 1 </dev/null
  [ "$status" -eq 0 ]
  [[ $output == *"verify_pull_marker (skipped)"* ]]
  [[ $output == *"the pull marker was not verified"* ]]
}

@test "verify_pull_marker: a failed pull leaves the step skipped" {
  use_stubs ansible-pull
  ansible_pull_conf
  export ANSIBLE_PULL_RC=1
  run "$SCRIPT" --stage 1 </dev/null
  [ "$status" -eq 0 ]
  [[ $output == *"verify_pull_marker (skipped)"* ]]
}

# --- fact 18: no repo priorities or flatpaks ------------------------------

@test "fact 18: script does not touch DNF priorities or install flatpaks" {
  run grep -niE 'priority|flatpak install|flatpak remote|config-manager' "$SCRIPT" "$LAUNCHER"
  [ "$status" -eq 1 ]
}

# --- stage 2: the yadm offer -----------------------------------------------

@test "stage 2 offers Run, Show commands and Skip (skip declines without nagging)" {
  answers "Skip for this machine"
  run "$SCRIPT" --stage 2 </dev/null
  [ "$status" -eq 2 ]
  grep -q "declined" "$STAGE2_MARKER"
  ! grep -qE '^(yadm|git|curl) ' "$STUB_LOG"
}

@test "stage 2: a cancelled offer leaves no marker; the offer stays available" {
  : >"$GUM_QUEUE"
  run "$SCRIPT" --stage 2 </dev/null
  [ "$status" -eq 2 ]
  [ ! -e "$STAGE2_MARKER" ]
  [[ $output == *"No choice made"* ]]
}

@test "stage 2: Show commands prints the delegated yadm bootstrap command" {
  answers "Show commands"
  run "$SCRIPT" --stage 2 </dev/null
  [ "$status" -eq 0 ]
  printed "yadm clone --bootstrap $DOTS"
  ! printed "yadm clone --no-bootstrap $DOTS"
  [ -s "$STAGE2_MARKER" ]
  [[ $output == *"Stage 2 will not open at login again"* ]]
}

@test "stage 2: an installed yadm prints no download command" {
  answers "Run yadm setup now"
  run "$SCRIPT" --stage 2 </dev/null
  [ "$status" -eq 0 ]
  [[ $output != *"curl "* ]]
}

@test "fact 10: stage 2 downloads a missing yadm before the delegated clone" {
  rm "$BIN/yadm"
  answers "Run yadm setup now"
  run "$SCRIPT" --stage 2 </dev/null
  [ "$status" -eq 0 ]
  logged "curl -fsSL -o $HOME/.local/bin/yadm https://github.com/yadm-dev/yadm/raw/master/yadm"
  [ -x "$HOME/.local/bin/yadm" ]
  [[ $output == *"yadm installed"*"yadm clone --bootstrap $DOTS"* ]]
}

@test "fact 10: a failed yadm download prints the manual download command and stays retryable" {
  rm "$BIN/yadm"
  echo 6 >"$CURL_QUEUE"
  answers "Show commands"
  run "$SCRIPT" --stage 2 </dev/null
  [ "$status" -eq 0 ]
  [ ! -e "$HOME/.local/bin/yadm" ]
  printed "mkdir -p ~/.local/bin && curl -fsSL -o ~/.local/bin/yadm https://github.com/yadm-dev/yadm/raw/master/yadm && chmod 0755 ~/.local/bin/yadm"
  printed "yadm clone --bootstrap $DOTS"
}

@test "fact 12: SYNCOPATED_DOTFILES_URL changes the offered clone URL" {
  export SYNCOPATED_DOTFILES_URL=https://example.com/me/dots.git
  answers "Show commands"
  run "$SCRIPT" --stage 2 </dev/null
  [ "$status" -eq 0 ]
  printed "yadm clone --bootstrap https://example.com/me/dots.git"
}

# --- stage 2: delegated auto-run --------------------------------------------

@test "stage 2 auto-run delegates to yadm clone --bootstrap exactly" {
  answers "Run yadm setup now"
  run "$SCRIPT" --stage 2 </dev/null
  [ "$status" -eq 0 ]
  logged "yadm clone --bootstrap $DOTS"
  [[ $output == *"yadm (ok)"*"clone+bootstrap (ok)"*"report (ok)"* ]]
  [ -s "$STAGE2_MARKER" ]
  [[ $output == *"Stage 2 will not open at login again"* ]]
}

@test "stage 2 never writes the machine pull marker" {
  answers "Run yadm setup now"
  run "$SCRIPT" --stage 2 </dev/null
  [ "$status" -eq 0 ]
  [ ! -e "$SYNCOPATED_FIRSTBOOT_MACHINE_MARKER" ]
}

@test "a failed yadm download advises the manual command and offers retry/abort" {
  rm "$BIN/yadm"
  echo 6 >"$CURL_QUEUE"
  answers "Run yadm setup now" "Abort"
  run "$SCRIPT" --stage 2 </dev/null
  [ "$status" -eq 1 ]
  [[ $output == *"yadm (failed)"* ]]
  [ ! -e "$STAGE2_MARKER" ]
}

@test "a failed delegated bootstrap relays the failure and honors Retry" {
  answers "Run yadm setup now" "Retry" "Abort"
  export YADM_CLONE_RC=1
  run "$SCRIPT" --stage 2 </dev/null
  [ "$status" -eq 1 ]
  [ "$(grep -cx "yadm clone --bootstrap $DOTS" "$STUB_LOG")" -eq 2 ]
  [[ $output == *"yadm clone --bootstrap failed"* ]]
  [ ! -e "$STAGE2_MARKER" ]
}

@test "a retried delegated bootstrap can then succeed" {
  # The first clone fails, the user retries, the second clone succeeds.
  export YADM_RC_QUEUE="$BATS_TEST_TMPDIR/yadm-rc.queue"
  printf '1\n0\n' >"$YADM_RC_QUEUE"
  answers "Run yadm setup now" "Retry"
  run "$SCRIPT" --stage 2 </dev/null
  [ "$status" -eq 0 ]
  [ "$(grep -cx "yadm clone --bootstrap $DOTS" "$STUB_LOG")" -eq 2 ]
  [ -s "$STAGE2_MARKER" ]
  [[ $output == *"clone+bootstrap (ok)"*"report (ok)"* ]]
}

@test "stage 2 failure can fall back to showing the commands" {
  export YADM_CLONE_RC=1
  answers "Run yadm setup now" "Show commands"
  run "$SCRIPT" --stage 2 </dev/null
  [ "$status" -eq 1 ]
  printed "yadm clone --bootstrap $DOTS"
  [ ! -e "$STAGE2_MARKER" ]
}

@test "stage 2 honors the SYNCOPATED_STAGE2_MARKER path override" {
  export SYNCOPATED_STAGE2_MARKER="$BATS_TEST_TMPDIR/custom-stage2.done"
  answers "Skip for this machine"
  run "$SCRIPT" --stage 2 </dev/null
  [ "$status" -eq 2 ]
  [ -e "$SYNCOPATED_STAGE2_MARKER" ]
  [ ! -e "$STAGE2_MARKER" ]
}

@test "stage 2 without gum completes the run with plain prompts" {
  rm "$BIN/gum"
  use_stubs yadm
  run "$SCRIPT" --stage 2 <<<"1"
  [ "$status" -eq 0 ]
  logged "yadm clone --bootstrap $DOTS"
  [ -s "$STAGE2_MARKER" ]
  ! grep -q '^gum ' "$STUB_LOG"
}

# --- by-name and summary ---------------------------------------------------

@test "fact 23: running stage 2 by name ignores the stage-2 marker" {
  mkdir -p "${STAGE2_MARKER%/*}"
  printf '2026-01-04T00:00:00+00:00\n' >"$STAGE2_MARKER"
  answers "Skip for this machine"
  run "$SCRIPT" --stage 2 </dev/null
  [ "$status" -eq 2 ]
  [[ $output == *"completed before (2026-01-04T00:00:00+00:00)"* ]]
  grep -qE '^gum choose' "$STUB_LOG"
}

@test "fact 23: bare by-name run on a converged machine shows both timestamps" {
  machine_marked
  mkdir -p "${STAGE2_MARKER%/*}"
  printf '2026-01-05T00:00:00+00:00\n' >"$STAGE2_MARKER"
  run "$SCRIPT" </dev/null
  [ "$status" -eq 0 ]
  [[ $output == *"Stage 1 (system convergence) completed before (2026-01-01T00:00:00+00:00)"* ]]
  [[ $output == *"Stage 2 (dotfiles) completed before (2026-01-05T00:00:00+00:00)"* ]]
  printed "yadm clone --bootstrap $DOTS"
}

# --- gpu-free invariants ---------------------------------------------------

@test "dotfiles: stage 1 runs no yadm or git command" {
  rm "$BIN/yadm"
  run "$SCRIPT" --stage 1 </dev/null
  [ "$status" -eq 0 ]
  ! grep -qE '^(yadm|git|sudo yadm) ' "$STUB_LOG"
  [ ! -e "$HOME/.local/share/yadm" ]
}

@test "dotfiles: stage 1 asks no dotfiles question" {
  run "$SCRIPT" --stage 1 </dev/null
  [ "$status" -eq 0 ]
  ! grep -qE '^gum (choose|input)' "$STUB_LOG"
}

# --- fact 9: launcher ------------------------------------------------------

@test "fact 9: launcher opens a terminal running the script with --stage 2" {
  use_terminal ptyxis
  run "$LAUNCHER"
  [ "$status" -eq 0 ]
  grep -q '^ptyxis .*syncopated-firstboot' "$STUB_LOG"
  grep -q -- '--stage 2' "$STUB_LOG"
  ! grep -q 'sudo' "$STUB_LOG"
}

@test "fact 9: launcher prefers xdg-terminal-exec over ptyxis" {
  use_terminal ptyxis
  use_terminal xdg-terminal-exec
  run "$LAUNCHER"
  [ "$status" -eq 0 ]
  grep -q '^xdg-terminal-exec ' "$STUB_LOG"
  ! grep -q '^ptyxis ' "$STUB_LOG"
}

@test "fact 9: launcher never contains sudo" {
  run grep -n 'sudo' "$LAUNCHER"
  [ "$status" -eq 1 ]
}

@test "fact 9: launcher asks the script to pause on exit instead of pausing itself" {
  use_terminal ptyxis
  run "$LAUNCHER"
  [ "$status" -eq 0 ]
  grep -q '^ptyxis .*SYNCOPATED_PAUSE_ON_EXIT=1 .*syncopated-firstboot' "$STUB_LOG"
  ! grep -q 'read ' "$STUB_LOG"
}

# --- fact 21/22: marker gating of the launcher ------------------------------

@test "fact 21: launcher does nothing when the stage-2 marker exists" {
  use_terminal ptyxis
  touch_stage2
  run "$LAUNCHER"
  [ "$status" -eq 0 ]
  [ ! -s "$STUB_LOG" ]
}

@test "fact 21: legacy firstboot.done also silences the launcher" {
  use_terminal ptyxis
  mkdir -p "${LEGACY_MARKER%/*}"
  : >"$LEGACY_MARKER"
  run "$LAUNCHER"
  [ "$status" -eq 0 ]
  [ ! -s "$STUB_LOG" ]
}

@test "fact 21: another user's stage-2 marker does not suppress the launcher" {
  use_terminal ptyxis
  touch_stage2
  export HOME="$BATS_TEST_TMPDIR/other" XDG_STATE_HOME=
  mkdir -p "$HOME"
  run "$LAUNCHER"
  [ "$status" -eq 0 ]
  grep -q '^ptyxis ' "$STUB_LOG"
}

@test "fact 22: launcher opens stage 2 again after a stage-1 reboot" {
  use_terminal ptyxis
  export DNF_UPDATES=1
  answers "Reboot now"
  run "$SCRIPT" --stage 1 </dev/null
  : >"$STUB_LOG"
  run "$LAUNCHER"
  [ "$status" -eq 0 ]
  grep -q '^ptyxis ' "$STUB_LOG"
}

# --- concurrency ----------------------------------------------------------

@test "a second instance exits while the lock is held" {
  exec 8>"$XDG_RUNTIME_DIR/syncopated-firstboot.lock"
  flock -n 8
  run "$SCRIPT" --stage 1 </dev/null
  exec 8>&-
  [ "$status" -eq 0 ]
  [[ $output == *"already running"* ]]
  [[ $output != *"yadm clone"* ]]
  ! grep -q '^sudo ' "$STUB_LOG"
}

# --- fact-profile-d: profile.d/syncopated-firstboot.sh -------------------

profile_mock_bin() {
  printf '#!/bin/sh\necho "FIRSTBOOT_TRIGGERED $*" >>"%s"\n' "$STUB_LOG" >"$BATS_TEST_TMPDIR/bin/syncopated-firstboot"
  chmod +x "$BATS_TEST_TMPDIR/bin/syncopated-firstboot"
}

profile_tty() {
  printf '#!/bin/sh\necho "%s"\n' "$1" >"$BIN/tty"
  chmod +x "$BIN/tty"
}

@test "profile hook: triggers syncopated-firstboot --stage 1 on interactive tty1 login" {
  profile_mock_bin
  profile_tty "/dev/tty1"
  export SYNCOPATED_FIRSTBOOT_BIN="$BATS_TEST_TMPDIR/bin/syncopated-firstboot"
  run bash -i -c "PATH='$BIN:$SYS_BIN'; unset SSH_CONNECTION SSH_TTY SSH_CLIENT; source '$PROFILE_HOOK'"
  [ "$status" -eq 0 ]
  logged "FIRSTBOOT_TRIGGERED --stage 1"
}

@test "profile hook: exits immediately when SSH session is detected" {
  profile_mock_bin
  profile_tty "/dev/tty1"
  export SYNCOPATED_FIRSTBOOT_BIN="$BATS_TEST_TMPDIR/bin/syncopated-firstboot"
  run bash -i -c "PATH='$BIN:$SYS_BIN'; export SSH_CONNECTION='10.0.0.1 50000 10.0.0.2 22'; source '$PROFILE_HOOK'"
  [ "$status" -eq 0 ]
  ! logged "FIRSTBOOT_TRIGGERED"
}

@test "profile hook: exits immediately when terminal is not tty1" {
  profile_mock_bin
  profile_tty "/dev/tty2"
  export SYNCOPATED_FIRSTBOOT_BIN="$BATS_TEST_TMPDIR/bin/syncopated-firstboot"
  run bash -i -c "PATH='$BIN:$SYS_BIN'; unset SSH_CONNECTION SSH_TTY SSH_CLIENT; source '$PROFILE_HOOK'"
  [ "$status" -eq 0 ]
  ! logged "FIRSTBOOT_TRIGGERED"
}

@test "profile hook: exits immediately when non-interactive" {
  profile_mock_bin
  profile_tty "/dev/tty1"
  export SYNCOPATED_FIRSTBOOT_BIN="$BATS_TEST_TMPDIR/bin/syncopated-firstboot"
  run bash -c "PATH='$BIN:$SYS_BIN'; unset SSH_CONNECTION SSH_TTY SSH_CLIENT; source '$PROFILE_HOOK'"
  [ "$status" -eq 0 ]
  ! logged "FIRSTBOOT_TRIGGERED"
}

@test "profile hook: stays silent when the machine pull marker exists" {
  profile_mock_bin
  profile_tty "/dev/tty1"
  machine_marked
  export SYNCOPATED_FIRSTBOOT_BIN="$BATS_TEST_TMPDIR/bin/syncopated-firstboot"
  run bash -i -c "PATH='$BIN:$SYS_BIN'; unset SSH_CONNECTION SSH_TTY SSH_CLIENT; source '$PROFILE_HOOK'"
  [ "$status" -eq 0 ]
  ! logged "FIRSTBOOT_TRIGGERED"
}

@test "profile hook: sources SYNCOPATED_PATH_HOOK before running syncopated-firstboot" {
  local mock_bin="$BATS_TEST_TMPDIR/bin/syncopated-firstboot"
  local path_hook="$BATS_TEST_TMPDIR/path-hook.sh"
  printf '#!/bin/sh\nexport HOOK_SOURCED=yes\n' >"$path_hook"
  printf '#!/bin/sh\necho "FIRSTBOOT_HOOK_SOURCED=${HOOK_SOURCED:-no}" >>"%s"\n' "$STUB_LOG" >"$mock_bin"
  chmod +x "$mock_bin"
  profile_tty "/dev/tty1"
  export SYNCOPATED_PATH_HOOK="$path_hook"
  export SYNCOPATED_FIRSTBOOT_BIN="$mock_bin"
  run bash -i -c "PATH='$BIN:$SYS_BIN'; unset SSH_CONNECTION SSH_TTY SSH_CLIENT; source '$PROFILE_HOOK'"
  [ "$status" -eq 0 ]
  logged "FIRSTBOOT_HOOK_SOURCED=yes"
}

# --- toolchains: PATH, managed python, and non-zero exit on sub-step error -

@test "toolchains: uses --managed-python, puts ~/.local/bin and ~/.bun/bin on PATH, and exits 0 when all succeed" {
  local tc_script="$ROLE_DIR/files/firstboot/syncopated-toolchains"
  printf '#!/bin/sh\necho "uv $*" >>"%s"\nif [ "$1" = "python" ] && [ "$2" = "find" ]; then echo "%s/.local/share/uv/python/cpython-3.14/bin/python3.14"; fi\n' \
    "$STUB_LOG" "$HOME" >"$BIN/uv"
  chmod +x "$BIN/uv"
  mkdir -p "$HOME/.bun/bin"
  printf '#!/bin/sh\necho "1.2.0"\n' >"$HOME/.bun/bin/bun"
  chmod +x "$HOME/.bun/bin/bun"

  export SYNCOPATED_SKIP_RBENV_INSTALL=1
  run "$tc_script"
  [ "$status" -eq 0 ]
  logged "uv python install --managed-python 3.14"
  logged "uv python find --managed-python 3.14"
  [ "$(readlink "$HOME/.local/bin/python3")" = "$HOME/.local/share/uv/python/cpython-3.14/bin/python3.14" ]
  [[ $output == *"bun already installed (1.2.0)"* ]]
}

@test "toolchains: exits non-zero when a sub-step fails so firstboot marks toolchains (failed)" {
  local tc_script="$ROLE_DIR/files/firstboot/syncopated-toolchains"
  printf '#!/bin/sh\nif [ "$1" = "versions" ]; then exit 0; fi\nexit 1\n' >"$BIN/rbenv"
  printf '#!/bin/sh\nexit 0\n' >"$BIN/gcc"
  printf '#!/bin/sh\nexit 0\n' >"$BIN/make"
  mkdir -p "$HOME/.bun/bin"
  printf '#!/bin/sh\necho "1.2.0"\n' >"$HOME/.bun/bin/bun"
  chmod +x "$BIN/rbenv" "$BIN/gcc" "$BIN/make" "$HOME/.bun/bin/bun"

  run "$tc_script"
  [ "$status" -eq 1 ]
  [[ $output == *"Ruby setup had errors (continuing)"* ]]
  [[ $output == *"Toolchain setup finished with errors."* ]]
}
