#!/usr/bin/env bash
# /etc/profile.d/syncopated-firstboot.sh: trigger syncopated-firstboot on local console login.
# Runs on interactive login shells on /dev/tty1 for regular users when firstboot is not done.
# shellcheck disable=SC2317

# Exit if non-interactive shell
[[ $- == *i* ]] || return 0 2>/dev/null || exit 0

# Exit if SSH session
if [[ -n "${SSH_CONNECTION:-}" ]] || [[ -n "${SSH_TTY:-}" ]] || [[ -n "${SSH_CLIENT:-}" ]]; then
  return 0 2>/dev/null || exit 0
fi

# Exit if root user
if [[ ${EUID:-$(id -u)} -eq 0 ]]; then
  return 0 2>/dev/null || exit 0
fi

# Trigger only on tty1
if [[ $(tty 2>/dev/null) != "/dev/tty1" ]]; then
  return 0 2>/dev/null || exit 0
fi

# Exit if firstboot marker already exists
_state_dir="${XDG_STATE_HOME:-$HOME/.local/state}/syncopated"
if [[ -f "$_state_dir/firstboot.done" ]]; then
  return 0 2>/dev/null || exit 0
fi

# Ensure deterministic PATH and rbenv shims are loaded before firstboot runs
# (syncopated-firstboot.sh collates before syncopated-path.sh in /etc/profile.d/).
_path_hook="${SYNCOPATED_PATH_HOOK:-/etc/profile.d/syncopated-path.sh}"
if [[ -r "$_path_hook" ]]; then
  # shellcheck source=/dev/null
  . "$_path_hook"
fi

# Execute syncopated-firstboot
_firstboot_bin="${SYNCOPATED_FIRSTBOOT_BIN:-/usr/local/bin/syncopated-firstboot}"
if [[ -x "$_firstboot_bin" ]]; then
  "$_firstboot_bin"
fi
