# Facts

- The installer kickstart sets multi-user.target as the initial default systemd target during %post.
- Kickstart enforces password expiration (chage -d 0) on created users so local console login requires changing the initial password before shell access.
- A profile hook at /etc/profile.d/syncopated-firstboot.sh is deployed into blueprints via blueprint firstboot files.
- The profile hook triggers syncopated-firstboot only on interactive login on /dev/tty1 when the user is not root and firstboot.done does not exist.
- The profile hook exits immediately without action during SSH logins, secondary virtual consoles, non-interactive shells, or when firstboot.done already exists.
- The XDG desktop autostart entry syncopated-firstboot.desktop is retained as a fallback and exits immediately if firstboot.done already exists.
- When syncopated-firstboot completes setup steps, it configures graphical.target as the default systemd target via systemctl set-default graphical.target.
- If a display manager is installed, syncopated-firstboot prompts the user to switch to graphical mode immediately or reboot, executing systemctl isolate graphical.target upon confirmation.
- When package updates were installed during firstboot, the existing reboot prompt restarts the system directly into the new graphical.target default.
- The repetitive Ansible debug task polling loop in roles/osbuild/tasks/build_poll.yml is replaced with an inline progress polling mechanism that eliminates multi-task scrolling output.
- On interactive TTYs, the inline progress mechanism updates a single terminal line dynamically in place showing pipeline name, stage step/total, stage name, progress bar/spinner, and elapsed time.
- When running in non-interactive environments or CI without a TTY, the progress poller prints clean periodic single-line status records without carriage returns.
- When the build finishes or fails, the inline progress poller concludes cleanly, displaying final status, duration, and exit code, and propagates failures to the playbook.
- Existing BATS test suite in roles/osbuild/tests/firstboot/ is updated to test the tty1 profile hook, SSH skipping, and graphical target transition prompt.
- Kickstart BATS and Python validation tests verify the presence of multi-user.target in the rendered kickstart %post section.
