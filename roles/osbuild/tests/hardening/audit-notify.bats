#!/usr/bin/env bats
# Tests for files/scripts/syncopated-audit-notify.sh, the notify-send
# fallback path (audit-warn.bats covers the gdbus path). PATH holds only
# stubs, so neither the real gdbus nor the real notify-send can leak in:
# a wheel user with the low-space state file gets a critical notification,
# without a state file (the volume has space) or outside wheel nothing is
# shown, and with no notifier binary at all the script fails.

setup() {
  SCRIPTS="$(cd "$BATS_TEST_DIRNAME/../../files/scripts" && pwd)"
  export SYNC_AUDIT_STATE="$BATS_TEST_TMPDIR/run/audit-space-low"
  ARGS="$BATS_TEST_TMPDIR/notify.args"
  STUBS="$BATS_TEST_TMPDIR/stubs"
  mkdir -p "$STUBS" "$(dirname "$SYNC_AUDIT_STATE")"
  stub_env() {
    rm -rf "$STUBS"
    mkdir -p "$STUBS"
    printf '#!/bin/sh\necho "users %s"\n' "$1" >"$STUBS/id"
    printf '#!/bin/sh\nexec /usr/bin/grep "$@"\n' >"$STUBS/grep"
    printf '#!/bin/sh\nexec /usr/bin/head "$@"\n' >"$STUBS/head"
    chmod +x "$STUBS/id" "$STUBS/grep" "$STUBS/head"
  }
}

notify() { PATH="$STUBS" /usr/bin/bash "$SCRIPTS/syncopated-audit-notify.sh"; }

@test "wheel user with the low-space state gets a critical notify-send" {
  stub_env wheel
  printf '#!/bin/sh\nprintf "%%s\\n" "$@" >"%s"\n' "$ARGS" >"$STUBS/notify-send"
  chmod +x "$STUBS/notify-send"
  echo "The audit log volume /var/log/audit is 80% full" >"$SYNC_AUDIT_STATE"
  run notify
  [ "$status" -eq 0 ]
  grep -q -- "--urgency=critical" "$ARGS"
  grep -q -- "--app-name=Syncopated" "$ARGS"
  grep -q "Audit log space is running low" "$ARGS"
  grep -q "80% full" "$ARGS"
}

@test "no state file (the volume has space): silent, exit 0" {
  stub_env wheel
  printf '#!/bin/sh\nprintf "%%s\\n" "$@" >"%s"\n' "$ARGS" >"$STUBS/notify-send"
  chmod +x "$STUBS/notify-send"
  run notify
  [ "$status" -eq 0 ]
  [ ! -e "$ARGS" ]
}

@test "user outside wheel sees nothing" {
  stub_env audio
  printf '#!/bin/sh\nprintf "%%s\\n" "$@" >"%s"\n' "$ARGS" >"$STUBS/notify-send"
  chmod +x "$STUBS/notify-send"
  echo "low" >"$SYNC_AUDIT_STATE"
  run notify
  [ "$status" -eq 0 ]
  [ ! -e "$ARGS" ]
}

@test "no notifier binary available: exit 1" {
  stub_env wheel
  echo "low" >"$SYNC_AUDIT_STATE"
  run notify
  [ "$status" -eq 1 ]
  [ ! -e "$ARGS" ]
}
