# frozen_string_literal: true

def install_tasks(path)
  @install_path = File.join(ROOT, path)
  YAML.safe_load_file(@install_path)
end

def gem_tasks(path, name)
  install_tasks(path).select { |t| t.key?("community.general.gem") && t["community.general.gem"]["name"] == name } +
    install_tasks(path).select { |t| t.key?("community.general.gem") && Array(t["loop"]).include?(name) }
end

def progress_gem_copy(path)
  install_tasks(path).find do |t|
    t.key?("ansible.builtin.copy") && t["ansible.builtin.copy"]["dest"].to_s.include?("_osbuild_progress_gem_file")
  end
end

def readme_section
  text = File.read(File.join(ROOT, "README.md"))
  start = text.index(/^#+ .*#{Regexp.escape(@heading)}/)
  level = text[start..][/\A#+/].length
  rest = text[start..].lines.drop(1).join
  stop = rest.index(/^\#{1,#{level}} /) || rest.length
  rest[0, stop]
end

# --- provisioning --------------------------------------------------------

Then(/^"([^"]+)" has an "ansible.builtin.dnf" task with "become: true" referencing "([^"]+)"$/) do |path, var_name|
  task = install_tasks(path).find do |t|
    t.key?("ansible.builtin.dnf") && t["ansible.builtin.dnf"]["name"].to_s.include?(var_name)
  end
  expect(task).not_to be_nil
  expect(task["become"]).to be(true)
end

Then(/^"([^"]+)" defines "([^"]+)" for ((?:"[^"]*"(?:, | and )?)+)$/) do |path, var_name, list|
  defaults = YAML.safe_load_file(File.join(ROOT, path))
  mapping = defaults[var_name]
  expect(mapping).to be_a(Hash)
  expected = {
    "Fedora" => %w[ruby ruby-devel rubygems rubygem-activemodel rubygem-activesupport rubygem-json],
    "AlmaLinux" => %w[ruby ruby-devel rubygems rubygem-json],
    "Rocky" => %w[ruby ruby-devel rubygems rubygem-json]
  }
  quoted_list(list).each do |distro|
    expect(mapping[distro]).to eq(expected.fetch(distro))
  end
end

Then(/^"([^"]+)" has a "community.general.gem" task for "([^"]*)" with:$/) do |path, name, table|
  task = gem_tasks(path, name).first
  expect(task).not_to be_nil
  settings = task["community.general.gem"].merge(task.slice("become"))
  table.raw.each { |key, value| expect(settings[key].to_s).to eq(value) }
end

Then(/^"([^"]+)" has a task running "([^"]*)" with "delegate_to: localhost" and "run_once: true"$/) do |path, command|
  task = install_tasks(path).find { |t| t.dig("ansible.builtin.command", "cmd") == command }
  expect(task).not_to be_nil
  expect(task.slice("delegate_to", "run_once")).to eq("delegate_to" => "localhost", "run_once" => true)
end

Then(/^it has an "ansible.builtin.copy" task that copies the built .gem to the host$/) do
  task = progress_gem_copy(@install_path.delete_prefix("#{ROOT}/"))
  expect(task["ansible.builtin.copy"]["src"]).to include("_osbuild_progress_gem_file")
  expect(task["ansible.builtin.copy"]["dest"]).to include("_osbuild_progress_gem_file")
end

Then(/^it has a "community.general.gem" task for "([^"]*)" with "gem_source" set to the copied path, "user_install: false" and "become: true"$/) do |name|
  path = @install_path.delete_prefix("#{ROOT}/")
  task = gem_tasks(path, name).first
  copy = progress_gem_copy(path)
  expect(task["community.general.gem"]["gem_source"]).to eq(copy["ansible.builtin.copy"]["dest"])
  expect(task["community.general.gem"]["user_install"]).to be(false)
  expect(task["become"]).to be(true)
end

Then(/^it has an "ansible.builtin.file" task symlinking "([^"]*)" to "([^"]*)"$/) do |src, dest|
  path = @install_path.delete_prefix("#{ROOT}/")
  task = install_tasks(path).find do |t|
    file = t["ansible.builtin.file"]
    file && file["state"] == "link" && file["src"] == src && file["dest"] == dest
  end
  expect(task).not_to be_nil
  expect(task["become"]).to be(true)
end

Then(/^the "ansible.builtin.copy" task for the osbuild_progress .gem in "([^"]+)" has:$/) do |path, table|
  @copy_task = progress_gem_copy(path)
  @install_list = install_tasks(path)
  settings = @copy_task["ansible.builtin.copy"].merge(@copy_task.slice("become"))
  table.raw.each { |key, value| expect(settings[key].to_s).to eq(value) }
end

Then(/^its dest is not under "([^"]*)" or "([^"]*)"$/) do |first, second|
  dest = @copy_task["ansible.builtin.copy"]["dest"]
  defaults = YAML.safe_load_file(File.join(ROOT, "roles/osbuild/defaults/main.yml"))
  resolved = dest.gsub(/\{\{\s*(\w+)\s*\}\}/) { defaults.fetch(Regexp.last_match(1), "") }
  [first, second].each { |dir| expect(resolved).not_to start_with("#{dir}/") }
end

Then(/^the dest directory is created with owner "([^"]*)" and mode "([^"]*)" before the copy$/) do |owner, mode|
  dir = File.dirname(@copy_task["ansible.builtin.copy"]["dest"])
  index = @install_list.index { |t| t.key?("ansible.builtin.file") && t["ansible.builtin.file"]["path"] == dir }
  expect(index).not_to be_nil
  file = @install_list[index]["ansible.builtin.file"]
  expect(file.slice("state", "owner", "mode")).to eq("state" => "directory", "owner" => owner, "mode" => mode)
  expect(index).to be < @install_list.index(@copy_task)
end

# --- README --------------------------------------------------------------

Then(/^"README.md" has a heading containing "([^"]*)"$/) do |heading|
  @heading = heading
  expect(File.read(File.join(ROOT, "README.md"))).to match(/^#+ .*#{Regexp.escape(heading)}/)
end

Then(/^that section names each of the fields:$/) do |table|
  section = readme_section
  table.raw.flatten.each { |field| expect(section).to include("`#{field}`") }
end

Then(/^that section lists the (?:event|phase) values ((?:"[^"]*"(?:, | and )?)+)$/) do |list|
  section = readme_section
  quoted_list(list).each { |value| expect(section).to include(%("#{value}")) }
end

Then(/^that section names the path "([^"]*)"$/) do |path|
  expect(readme_section).to include(path)
end

# --- quality gates -------------------------------------------------------

Then(/^the run has examples whose file paths include:$/) do |table|
  report = JSON.parse(@stdout[@stdout.index("{")..])
  paths = report["examples"].map { |e| e["file_path"].delete_prefix("./") }
  table.raw.flatten.each { |path| expect(paths).to include(path) }
end

Then(/^the parser examples read "([^"]*)" and "([^"]*)"$/) do |first, second|
  source = File.read(File.join(ROOT, "spec/osbuild_progress/parser_spec.rb"))
  [first, second].each { |path| expect(source).to include(File.basename(path)) }
end

Then(/^scenarios tagged ((?:"[^"]*"(?:, | and )?)+) ran and passed$/) do |list|
  features = JSON.parse(File.read(@cucumber_json))
  scenarios = features.flat_map { |f| f["elements"] || [] }
  quoted_list(list).each do |tag|
    tagged = scenarios.select { |s| (s["tags"] || []).any? { |t| t["name"] == tag } }
    expect(tagged).not_to be_empty, tag
    tagged.each { |s| expect(s["steps"].map { |st| st.dig("result", "status") }).to all(eq("passed")) }
  end
end
