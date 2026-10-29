# Goal — image-builder realtime progress module (Ruby)

Replace the shell `image-builder build` task in `roles/osbuild/tasks/build.yml` with a Ruby Ansible module, `osbuild_image_build`. The module is built on the `ansible_module` gem and a local stdlib-only `osbuild_progress` gem, and runs under system Ruby with `become`. While a build runs, it writes parsed progress to an append-only JSON Lines file. `ansible-playbook` shows that progress through a fire-and-poll loop, and a Bubble Tea and Lip Gloss viewer shows it in one panel per builder host.

- Shared understanding: [facts.md](facts.md) (25 accepted facts; `facts.meta.json` lists which of them need automated verification)
- Execution plan: [plan.md](plan.md) (approved). It follows the Rubyist route specifier → implementer → cleaner → hardener → verifier, with a checkpoint after the specifier.
- Decision record: [grill-decisions.md](grill-decisions.md), plus `interview-result.json` and `facts-result.json`

## Done when

1. Every fact whose `automatedVerification` is true has a passing check, and this command, run by the orchestrator rather than reported by a subagent, exits 0:
   `bundle exec rspec && bundle exec cucumber && bundle exec rubocop && ansible-lint roles/osbuild/tasks/build.yml roles/osbuild/tasks/build_poll.yml roles/osbuild/tasks/install.yml`
2. `roles/osbuild/tasks/bootc.yml` has no diff.
3. The verifier verdict is GO, with no Critical or High findings.
4. The fixture capture is in the repo, and the manual QA run of a real build on gir and on tinybot, with the viewer showing both panels, is done and recorded.
