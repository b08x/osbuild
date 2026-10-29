# Goal — justfile-build-recipes

## Goal

Add a root `Justfile` that is the single command interface for every build scenario
(installer ISO from an intent, bootc container, qcow2, Rocky CUDA container, Fedora 44 Vagrant box),
for the lint and test suites, for `scripts/package_tracker.py`, and for controller setup.
Recipes target one remote builder (`tinybot` by default, overridable), build inside the play,
and run unattended so a future CI/CD pipeline can call them directly. The composer workflow is removed.

## Shared understanding

`facts.md` — 30 accepted facts (facts 8 and 16 revised at plan review; see `facts.meta.json`).
Provenance: `grill-notes.md`, `facts-review.json`, `facts-result.json`.

## Execution plan

`plan.md` — 9 ordered steps with verification commands; approved through the Plannotator gate.

## Done condition

- Every fact in `facts.md` with `automatedVerification: true` passes its check in `plan.md`
  (`just --dry-run …`, `just --summary`, `just ci-lint`, `just ci-test`, `git grep`, `git check-ignore`).
- `just ci-lint` and `just ci-test` exit 0, or every failure is a pre-existing suite failure
  reported by name (plan risk 5).
- Manual facts confirmed: build output shows the artifact path (fact 13); AGENTS.md and README.md
  show the `just` recipes (fact 28); `just check-host && just iso fedora-44-workstation` completes
  on `tinybot` and prints the ISO path (fact 30).
- No CI pipeline file is added; no file named in fact 27 remains.
