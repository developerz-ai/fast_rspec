# frozen_string_literal: true

require 'rbconfig'

module FastRspec
  # Threads that autoload at the same time get in each other's way on every Ruby. JRuby takes one
  # lock for the constant and one for its file: a thread that defines the constant, because it
  # has required the file, and one that autoloads it can wait for each other for ever. So can
  # they on CRuby. TruffleRuby lets a thread have a class whose file another one is still loading,
  # without the constants further down in it. So what our libraries leave for later is loaded
  # before threads start.
  #
  # A file that requires a gem Ruby does not ship stays unloaded: loading it would load that
  # gem (mocha, rake, ...), which the suite may never use.
  #
  # On TruffleRuby the project's own modules need the same, or its tests fail by chance. Not in a Rails
  # app, where it would load the whole app; `config.eager_load` is for that.
  module Autoloads
    ROOTS = %i[RSpec Minitest FastRspec VCR WebMock FactoryBot Faker DatabaseCleaner SimpleCov].freeze
    # What the frontends leave of Ruby's own libraries.
    STDLIB = %i[Delegator Etc FileUtils OptionParser SimpleDelegator StringIO Tempfile].freeze
    RUBY_DIRS = RbConfig::CONFIG.values_at('rubylibdir', 'rubyarchdir').freeze
    # Threads never get to these if nothing has loaded them by now.
    NOT_FOR_THREADS = %w[
      fast_rspec/cli fast_rspec/doctor fast_rspec/isolation fast_rspec/runner/report fast_rspec/wiring/registry
    ].freeze
    EXTERNAL = /^\s*require ['"]([^'"]+)['"]/
    REQUIRE = /^[^#\n]*\brequire(_relative)?[ (]\s*['"]([^'"]+)['"]/
    NAME = Module.instance_method(:name) # some of ours define a `name` of their own
    CONSTANTS = Module.instance_method(:constants)

    class << self
      def settle!
        STDLIB.each { |name| Object.const_get(name) if Object.autoload?(name, false) }
        seen = {}.compare_by_identity
        ROOTS.each { |root| settle(Object.const_get(root), seen) if Object.const_defined?(root, false) }
        settle_project if RUBY_ENGINE == 'truffleruby' && !defined?(::Rails::Railtie)
      end

      # Whatever a file does when it fails to load, it will do again for the test that needs it.
      def settle_project(root = Dir.pwd, mod = Object, seen = {}.compare_by_identity)
        seen[mod] = true
        CONSTANTS.bind_call(mod, false).each do |name|
          value = project_constant(mod, name, root)
          settle_project(root, value, seen) if value.is_a?(Module) && !seen.key?(value)
        rescue StandardError, ScriptError, SystemExit => e
          FastRspec.debug { "not loaded before the threads start: #{name}: #{e.class}: #{e.message}" }
        end
      end

      private

      def settle(mod, seen)
        return if seen.key?(mod)

        seen[mod] = true
        mod.constants(false).each do |name|
          path = mod.autoload?(name, false)
          next if path && (NOT_FOR_THREADS.include?(path) || !ours?(path))

          value = mod.const_get(name, false)
          settle(value, seen) if value.is_a?(Module) && NAME.bind_call(value)&.start_with?("#{NAME.bind_call(mod)}::")
        end
      end

      # Nil if it is not the project's or should not be loaded.
      def project_constant(mod, name, root)
        path = mod.autoload?(name, false)
        file = path ? find(path) : mod.const_source_location(name, false)&.first
        return unless file && within?(file, root)
        return mod.const_get(name, false) if path && !loads_gem?(file, root)

        without_deprecations { mod.const_get(name, false) } unless path
      end

      # Nobody uses the constant here.
      def without_deprecations
        before = Warning[:deprecated]
        Warning[:deprecated] = false
        yield
      ensure
        Warning[:deprecated] = before
      end

      def within?(file, root)
        file.start_with?("#{root}/") && [LIB, *Gem.path].none? { |other| file.start_with?("#{other}/") }
      end

      def loads_gem?(file, root, seen = {})
        return false if seen[file]

        seen[file] = true
        File.read(file).scan(REQUIRE).any? do |relative, feature|
          required = find(relative ? File.expand_path(feature, File.dirname(file)) : feature)
          next false if $LOADED_FEATURES.include?(required)

          required && within?(required, root) ? loads_gem?(required, root, seen) : !shipped?(feature)
        end
      end

      def find(path) = $LOAD_PATH.resolve_feature_path(path)&.last

      def ours?(path)
        file = find(path)
        file&.start_with?(LIB) && File.read(file).scan(EXTERNAL).flatten.all? { |feature| shipped?(feature) }
      end

      def shipped?(feature)
        return true if feature.start_with?('fast_rspec')

        root = feature.split('/').first
        RUBY_DIRS.any? { |dir| Dir.exist?(File.join(dir, root)) || !Dir.glob("#{dir}/#{feature}.{rb,so}").empty? } ||
          Gem::Specification.find_by_name(root).default_gem?
      rescue Gem::MissingSpecError
        false
      end
    end
  end
end
