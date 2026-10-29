# QA procedure: image-builder progress module

Covers fact `manual-qa`: a real build on gir and a real build on tinybot both finish through the module, and `bin/osbuild-progress` shows both panels live. It also re-checks fact `fixtures`, which has no automated verification.

Hosts: gir (controller, `ansible_connection: local`, 192.168.41.10) and tinybot (192.168.41.11, reached over ssh). Run every command from the repository root on gir.

## Preconditions

1. Run `bundle exec rspec && bundle exec cucumber`.
   Expected: both exit 0.
2. Run `ssh -o BatchMode=yes 192.168.41.11 true`.
   Expected: exit 0 with no password or host-key prompt. If this fails, the tinybot panel shows an ssh error state in step 8, and QA cannot pass.
3. Run `git diff --exit-code 330dfd5 -- roles/osbuild/tasks/bootc.yml`.
   Expected: exit 0 with no output.

## Provisioning

4. Run the install tasks against the builder group, for example `ansible-playbook -i inventory/hosts.yml playbooks/<install playbook> --limit builder --ask-become-pass`.
   Expected: the play recap shows `failed=0` for gir and tinybot.
5. On each host, run `sudo ruby -e 'require "ansible_module"; require "osbuild_progress"; puts :ok'`. On tinybot, run it with `ssh -t 192.168.41.11 ...`.
   Expected: prints `ok` on both hosts. This confirms that root's gem path under `secure_path` includes `/usr/local/share/gems`.
6. On each host, run `ls -l /usr/local/share/gems/gems | grep -E 'osbuild_progress|ansible_module|virtus'`.
   Expected: all three gems are listed.
   Also run `sudo osbuild-progress-parse --help` on each host.
   Expected: prints CLI usage and exits 0, confirming root's `secure_path` can execute the parser binary.

## Live build on both hosts

7. In terminal A, run `bundle exec bin/osbuild-progress`.
   Expected: two panels appear, titled `gir` and `tinybot`. A panel with no build running shows a "waiting for" state, not an error and not an exit. `~/.cache/osbuild-progress/viewer.log` exists. No log lines are printed into the TUI.
8. In terminal B, run a real build against both hosts with a small blueprint, for example `ansible-playbook -i inventory/hosts.yml playbooks/build.yml --limit builder -e osbuild_image_type=qcow2 -e osbuild_distro=fedora-43 --ask-become-pass`.
   Expected in terminal B: roughly every 30 seconds, one `[build] ...` debug line per host. The lines follow the formats in `features/playbook_build.feature`, for example `[build] pipeline os · stage 4 org.osbuild.rpm · 3m10s`. The play does not block silently on the build task.
9. Watch terminal A while step 8 runs.
   Expected: both panels update live. Each panel shows the blueprint, distro and image type header, the current phase (`manifest`, then `build`, then `export`), the current pipeline and stage with a moving spinner, a progress bar, a rising elapsed time, and the last 5 log lines.
10. Wait for the play to finish.
    Expected: terminal B ends with `failed=0` for both hosts and a "BUILD COMPLETED SUCCESSFULLY" summary per host. Terminal A shows a green `FINISHED` banner on both panels.
11. On each host, run `ls -l /var/tmp/osbuild-logs/ && tail -n1 /var/tmp/osbuild-logs/current.progress.jsonl`.
    Expected: `current.progress.jsonl` is a symlink to `<blueprint>-<epoch>.progress.jsonl`. That file has mode `-rw-r--r--` and is owned by root. Its last line is a JSON object with `"event":"result"`, `"status":"FINISHED"`, `"exit_code":0`, and an absolute `image_path` under `osbuild_output_dir`.
12. On each host, run `ls -l <image_path from step 11> <osbuild_output_dir>/<osbuild_output_filename>`.
    Expected: both files exist and have the same size.
13. In terminal A, press `q`.
    Expected: the viewer exits with status 0 and the terminal is restored. Echo and cursor work normally.

## Failure path and viewer resilience

14. Repeat step 8 on tinybot only, with a blueprint that requests the package `this-package-does-not-exist-osbuild-fixture`. Run `bundle exec bin/osbuild-progress tinybot --exit-on-done` in terminal A first.
    Expected: the play fails with "Image build failed.". `/var/tmp/osbuild-logs/build-failure-<epoch>.log` on tinybot contains `Status: FAILED`, `Exit code: 1`, the progress file path, the command, and `missing packages: this-package-does-not-exist-osbuild-fixture`. The panel shows a red `FAILED` banner, and the viewer exits on its own.
15. With `bundle exec bin/osbuild-progress` running and a build in progress on tinybot, run `sudo systemctl restart sshd` on tinybot, or unplug its network for 10 seconds.
    Expected: the tinybot panel shows an error state that names the connection problem. The gir panel keeps updating, and the viewer does not exit. `~/.cache/osbuild-progress/viewer.log` has an entry that names tinybot.
16. Run `ls /var/tmp/osbuild-logs/*.progress.jsonl` on each host.
    Expected: progress files from earlier runs in this procedure are still present. Only the symlink moved.

## Fixture provenance (fact `fixtures`)

17. Read `spec/fixtures/image_builder/capture-notes.txt`, and run `cat spec/fixtures/image_builder/*.exit`.
    Expected: the notes name the host, image-builder version and command used. `failure.exit` is `1` and `success.exit` is `0`. Note: the brief says the fixtures were captured on tinybot, but the fact text says gir. Record which host was actually used, and correct the fact text or recapture.

## Pass criteria

Steps 1 to 17 all match their expected results. Record the image-builder version on each host (`rpm -q image-builder`). If it differs from 85, which is the version the fixtures were captured with, recapture the fixtures before accepting.
