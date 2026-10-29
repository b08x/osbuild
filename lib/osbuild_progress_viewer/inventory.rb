# frozen_string_literal: true

require "yaml"

module OsbuildProgressViewer
  # The builder hosts from an Ansible YAML inventory, in file order.
  class Inventory
    Host = Data.define(:name, :connection, :address) do
      def local?
        connection == "local"
      end
    end

    GROUP = "builder"

    attr_reader :hosts

    def self.load(path)
      new(YAML.safe_load_file(path, aliases: false) || {})
    rescue SystemCallError, Psych::Exception => e
      raise Error, "cannot read inventory #{path}: #{e.message}"
    end

    def initialize(data)
      @all_vars = data.dig("all", "vars") || {}
      group = find_group(data["all"] || {}, GROUP)
      @hosts = collect_hosts(group || {}, @all_vars)
    end

    def names
      @hosts.map(&:name)
    end

    def fetch(name)
      @hosts.find { |host| host.name == name }
    end

    private

    # Depth-first: the group +name+ under +node+'s children, else the first
    # match found under each child in file order.
    def find_group(node, name)
      children = node.is_a?(Hash) ? section(node, "children") : {}
      return children[name] if children[name].is_a?(Hash)

      children.each_value.lazy.filter_map { |child| find_group(child, name) }.first
    end

    def collect_hosts(group, inherited)
      vars = inherited.merge(section(group, "vars"))
      own = section(group, "hosts").map { |name, host_vars| host(name, vars.merge(host_vars || {})) }
      nested = section(group, "children").values.flat_map { |child| collect_hosts(child || {}, vars) }
      (own + nested).uniq(&:name)
    end

    def section(group, key)
      value = group[key]
      value.is_a?(Hash) ? value : {}
    end

    def host(name, vars)
      Host.new(name: name.to_s, connection: vars["ansible_connection"].to_s,
               address: (vars["ansible_host"] || name).to_s)
    end
  end
end
