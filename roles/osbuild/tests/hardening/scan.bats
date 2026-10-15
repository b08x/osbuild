#!/usr/bin/env bats
# Tests for files/scripts/syncopated-scan.sh. The SYNC_SCAN_* variables move
# every path into the test directory and SYNC_SCAN_ANY_USER=1 lifts the root
# requirement; oscap is a stub whose exit code ($OSCAP_RC) separates a
# complete evaluation (0, or 2 with rule failures) from an error (anything
# else). A complete evaluation exits 0 even with rule failures; an error
# anywhere exits 1.

setup() {
  SCRIPTS="$(cd "$BATS_TEST_DIRNAME/../../files/scripts" && pwd)"
  export SYNC_SCAN_CONF="$BATS_TEST_TMPDIR/scan.conf"
  export SYNC_SCAN_DIR="$BATS_TEST_TMPDIR/scans"
  export SYNC_SCAN_ANY_USER=1
  STUBS="$BATS_TEST_TMPDIR/stubs"
  mkdir -p "$STUBS" "$SYNC_SCAN_DIR"
  printf '#!/bin/sh\nwhile [ $# -gt 0 ]; do case $1 in --results-arf|--report) : >"$2"; shift 2;; *) shift;; esac; done\nprintf "Result pass 4\\nResult fail 1\\n"\nexit "${OSCAP_RC:-0}"\n' >"$STUBS/oscap"
  chmod +x "$STUBS/oscap"
  export SYNC_SCAN_OSCAP="$STUBS/oscap"
  : >"$BATS_TEST_TMPDIR/ds.xml"
  printf 'Profile id="xccdf_tailored"\n' >"$BATS_TEST_TMPDIR/tailoring.xml"
  {
    echo "DATASTREAM=$BATS_TEST_TMPDIR/ds.xml"
    echo "PROFILE=xccdf_stock"
    echo "TAILORING_FILES=$BATS_TEST_TMPDIR/tailoring.xml"
  } >"$SYNC_SCAN_CONF"
  unset OSCAP_RC
}

scan() { bash "$SCRIPTS/syncopated-scan.sh"; }

last_out() {
  ls -1d "$SYNC_SCAN_DIR"/*/ | tail -n1
}

@test "both evaluations pass: exit 0, both reports and a summary are written" {
  export OSCAP_RC=0
  run scan
  [ "$status" -eq 0 ]
  out=$(last_out)
  for f in stock-arf.xml stock-report.html stock.log \
           tailored-arf.xml tailored-report.html tailored.log \
           tailoring.xml summary.txt; do
    [ -e "$out/$f" ]
  done
  grep -q "stock profile:" "$out/summary.txt"
  grep -q "tailored profile:" "$out/summary.txt"
}

@test "rule failures (oscap exit 2) are still a complete evaluation: exit 0" {
  export OSCAP_RC=2
  run scan
  [ "$status" -eq 0 ]
  out=$(last_out)
  grep -q "stock profile: pass=1 fail=1" "$out/summary.txt"
  grep -q "tailored profile: pass=1 fail=1" "$out/summary.txt"
}

@test "an oscap error (exit 1) fails the scan: exit 1, log names the evaluation" {
  export OSCAP_RC=1
  run scan
  [ "$status" -eq 1 ]
  [[ "$output" == *"evaluation failed (oscap exit 1)"* ]]
}

@test "a missing data stream is an error before anything runs" {
  echo "DATASTREAM=$BATS_TEST_TMPDIR/no-such-ds.xml" >>"$SYNC_SCAN_CONF"
  run scan
  [ "$status" -eq 1 ]
  [[ "$output" == *"data stream $BATS_TEST_TMPDIR/no-such-ds.xml not found"* ]]
}

@test "a conf without DATASTREAM and PROFILE is refused" {
  : >"$SYNC_SCAN_CONF"
  run scan
  [ "$status" -eq 1 ]
  [[ "$output" == *"must set DATASTREAM and PROFILE"* ]]
}

@test "without SYNC_SCAN_ANY_USER the script insists on root" {
  [ "$(id -u)" -eq 0 ] && skip "running as root"
  unset SYNC_SCAN_ANY_USER
  run scan
  [ "$status" -eq 1 ]
  [[ "$output" == *"run as root"* ]]
}
