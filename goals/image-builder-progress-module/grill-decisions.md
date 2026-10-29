# Grill decisions — image-builder progress module

1. Ruby runtime on build hosts (gir local, tinybot SSH): system `/usr/bin/ruby` (3.4.10), module runs under `become: true`.
2. Gem provisioning: hybrid. dnf installs `ruby`, `rubygem-activemodel`, `rubygem-activesupport`, `rubygem-json`; `community.general.gem` (`user_install: false`, become) installs `virtus` and `ansible_module` into `/usr/local/share/gems`.
3. Progress source: one step. Module runs `image-builder build … --progress verbose --with-buildlog` and parses its text output.
4. Progress file: append-only JSON Lines at `{{ osbuild_log_dir }}/{{ osbuild_blueprint_name }}-<epoch>.progress.jsonl`, symlink `current.progress.jsonl` to newest; records `{ts, event, phase, pipeline, stage, step, total, elapsed_s, message}`; last record is `event: result`.
5. Playbook display: fire and poll. `async: osbuild_build_timeout`, `poll: 0`; recursive `tasks/build_poll.yml` (sleep `osbuild_progress_interval`=30, `async_status`, `tail -n1`, one debug line) until finished or timed out.
6. Viewer: `bin/osbuild-progress [HOST] [--file PATH]`, bubbletea + bubbles + lipgloss, multi-host panels for the `builder` group, local file read or `ssh host tail -F`; add `bubbletea`, `bubbles` to Gemfile, keep `ratatui_ruby`.
7. Module contract: `osbuild_image_build`; params `image_type`, `distro`, `blueprint`, `extra_repos=[]`, `image_size?`, `output_dir`, `progress_file`, `progress_link?`, `with_buildlog=true`; returns `changed`, `status`, `image_path`, `progress_file`, `exit_code`, `duration_s`, `stages[]`, `stdout_tail`, `stderr_tail`, `cmd` (argv); `fail_json` with same fields on failure; check mode returns `cmd` only; argv exec, no shell.
8. Verification: fixture capture (one success, one failure) from a real build on gir; RSpec (parser, module with stub, viewer model); Cucumber + stub `image-builder` driving `ansible-playbook` on localhost; manual QA on gir + tinybot; `ansible-lint` and `rubocop` gates.
