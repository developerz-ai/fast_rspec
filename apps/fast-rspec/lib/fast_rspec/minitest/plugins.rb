# frozen_string_literal: true

module Minitest
  @extensions = []

  # A plugin is a name, whose `Minitest.plugin_<name>_options` / `_init` live in
  # minitest/<name>_plugin.rb, or a module with `minitest_plugin_options` / `_init`.
  class << self
    attr_accessor :extensions

    def register_plugin(name_or_module)
      extensions << name_or_module
      nil
    end

    def load_by_name(*names)
      names.each do |name|
        require "minitest/#{name}_plugin"
        extensions << name.to_s
      end
    end
    # In minitest 5 only minitest/manual_plugins brings this. ActiveSupport calls it wherever it
    # exists, and then needs the plugin that only railties has.
    alias load load_by_name unless Minitest.legacy_api?

    def load_plugins
      return unless defined?(Gem)

      Gem.find_files('minitest/*_plugin.rb').each do |path|
        name = File.basename(path, '_plugin.rb')
        next if extensions.include?(name) || replaced_by_ours?(path, name)

        require path
        extensions << name
      end
    end

    def init_plugins(options) = each_plugin_hook(:init) { |receiver, hook| receiver.public_send(hook, options) }

    private

    def each_plugin_hook(event)
      extensions.each do |plugin|
        receiver, hook = plugin_hook(plugin, event)
        yield receiver, hook if receiver.respond_to?(hook)
      end
    end

    def plugin_hook(plugin, event)
      case plugin
      when Symbol, String then [self, :"plugin_#{plugin}_#{event}"]
      when Module then [plugin, :"minitest_plugin_#{event}"]
      else raise ArgumentError, "plugin is #{plugin.inspect}, but it must be a symbol, string or module"
      end
    end

    # An installed minitest ships plugins of its own beside its minitest.rb. Ours stand in for
    # them, except the ones minitest 5 never had.
    def replaced_by_ours?(path, name)
      directory = File.dirname(path)
      return false unless File.file?("#{directory}.rb")

      foreign = !File.identical?(directory, File.expand_path('../../compat/minitest', __dir__))
      foreign || (legacy_api? && name != 'pride')
    end
  end
end
