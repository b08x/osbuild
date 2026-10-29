# Grill notes — justfile-build-recipes

## Resolved

- Q0 scope: build recipes + test/validation recipes + package_tracker recipes.
- Q1 host targeting: default target is a remote builder (`tinybot`), not the local `gir`.
  Recipes pass `--limit {{host}}`; host overridable via variable/env. Recipes must
  run unattended as steps of a CI/CD pipeline (non-interactive, exit codes propagate).

## Open


- Q2 CI: option A. Justfile is the sole pipeline interface; pipeline files contain only
  `just <recipe>` calls. Ship CI-shaped aggregates (`ci-lint`, `ci-test`, `ci-build`).
  Writing `.gitlab-ci.yml` / GitHub Actions is a separate follow-up goal (out of scope).
- Q3 execution: option B. Build inside the play with `-e osbuild_only_generate=false`;
  one recipe per scenario. No separate ssh run step.
- Q4 artifacts: option A. Artifacts stay on the builder; recipes print the path.
  `fetch <name>` rsyncs `{{host}}:/var/tmp/osbuild-images/<name>-*` to `./dist/` (gitignored).
  `vagrant-add` depends on `fetch`. Registry push of bootc image deferred to pipeline goal.
- Finding: in-play build streams one progress line per async poll (build_poll.yml); privilege
  via `become`, so CI needs passwordless become on the builder. bootc play already builds in-play.
- Q5 intent resolution: option A. Arg resolves: existing path -> profiles/<n>.yml ->
  profiles/examples/<n>.yml -> exit 1 listing names. `just intents` lists local/example.
  Artifact name read from `intent.name` (python3 + PyYAML), not filename.
- Q6 scenarios: option C. Recipes: iso <intent>, bootc, qcow2 (fixed play defaults),
  cuda-container, vagrant, vagrant-add (needs fetch); support: default, intents, fetch,
  check-host. Build recipes forward trailing *args to ansible-playbook.
  composer_cli workflow excluded: no recipes.
- Q7 composer removal: in scope. Delete composer_cli.yml, playbooks/composer_cli.yml,
  roles/composer_cli/; drop references from AGENTS.md and README.md. CHANGELOG.md untouched.
- Q8 tests: option A. lint (ansible-lint, rubocop, shellcheck scripts/ bin/, validate-intents),
  test-py, test-bats, test-role (-i roles/osbuild/tests/inventory), test-ruby, test-features;
  test = all test-*; ci-lint/ci-test aggregates. Out of ci-test: test-manifest, test-vm <iso>, mutant.
- Q9 package_tracker: option A. pkg *args (passthrough via .venv python), pkg-tui,
  pkg-search <name>, pkg-verify <target> [component], pkg-verify-all (5 targets).
  add/remove only via pkg. pkg-verify-all not in ci-test.
- Q10 setup: option A. `setup` (venv if absent, pip -r requirements.txt, galaxy -r requirements.yml,
  bundle install; idempotent, no sudo; asserts ruby == .ruby-version else points to yadm bootstrap).
  `doctor` reports external tools found/missing. Add containers.podman to requirements.yml.
  vagrant-add sets RBENV_VERSION=system (shell alias not visible to just).
- Q11 verification: option C. tests/just/justfile.bats via `test-just` (in test/ci-test):
  fmt check, list names (no composer), dry-run expansions per recipe (--limit tinybot default,
  host override, osbuild_only_generate=false, *args passthrough), unknown intent exits 1 w/ list.
  [group()] attributes. Manual acceptance on tinybot: `just iso fedora-44-workstation`,
  `just bootc`, `just vagrant` all succeed and print artifact paths.
- Q11 Justfile verification: option B. No bats suite. ci-lint runs `just --fmt --check --unstable`
  and a `just --list` check. Manual acceptance: one real `just iso fedora-44-workstation` on tinybot.

Grilling resolved scope; interview bundle skipped, proceeding to fact sheet.
