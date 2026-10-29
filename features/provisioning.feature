# roles/osbuild/tasks/install.yml: Ruby runtime and gems for the module on every builder host.
# Static scenarios read the task file as YAML. The runtime check (root can require
# ansible_module and osbuild_progress) is qa-procedure.md steps 4-6, because it needs
# root on a real builder host.

@provisioning
Feature: Builder hosts get the Ruby runtime and gems the module needs
  As an operator
  I want install.yml to provision system Ruby and the module's gems on every builder host
  So that the module runs under become without a per-user Ruby

  @fact-provisioning
  Scenario: dnf installs system Ruby and the packaged gems
    Then "roles/osbuild/tasks/install.yml" has an "ansible.builtin.dnf" task with "become: true" referencing "osbuild_ruby_packages"
    And "roles/osbuild/defaults/main.yml" defines "osbuild_ruby_packages" for "Fedora", "AlmaLinux" and "Rocky"

  @fact-provisioning
  Scenario Outline: The remaining gems are installed system-wide
    Then "roles/osbuild/tasks/install.yml" has a "community.general.gem" task for "<gem>" with:
      | user_install | false |
      | become       | true  |
      | state        | present |

    Examples:
      | gem            |
      | virtus         |
      | ansible_module |

  @fact-provisioning
  Scenario: The local osbuild_progress gem is built once on the controller and installed on each host
    Then "roles/osbuild/tasks/install.yml" has a task running "gem build osbuild_progress.gemspec" with "delegate_to: localhost" and "run_once: true"
    And it has an "ansible.builtin.copy" task that copies the built .gem to the host
    And it has a "community.general.gem" task for "osbuild_progress" with "gem_source" set to the copied path, "user_install: false" and "become: true"
    And it has an "ansible.builtin.file" task symlinking "/usr/local/bin/osbuild-progress-parse" to "/usr/bin/osbuild-progress-parse"

  @fact-provisioning
  Scenario: The playbook that includes install.yml passes a syntax check
    When I run `ansible-playbook -i localhost, -e ansible_connection=local --syntax-check playbooks/build.yml`
    Then the command exits with status 0

  # ---------------- STRIDE: controller -> host file transfer of the .gem ----------------

  @stride @stride-tampering @stride-elevation-of-privilege
  Scenario: The copied .gem lands in a root-owned directory, not a world-writable one
    Then the "ansible.builtin.copy" task for the osbuild_progress .gem in "roles/osbuild/tasks/install.yml" has:
      | become | true   |
      | owner  | root   |
      | mode   | 0644   |
    And its dest is not under "/tmp" or "/var/tmp"
    And the dest directory is created with owner "root" and mode "0755" before the copy
