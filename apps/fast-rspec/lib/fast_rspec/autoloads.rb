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
    NAME = Module.instance_method(:name) # some of ours define a `name` of their own

    class << self
      def settle!
        STDLIB.each { |name| Object.const_get(name) if Object.autoload?(name, false) }
        seen = {}.compare_by_identity
        ROOTS.each { |root| settle(Object.const_get(root), seen) if Object.const_defined?(root, false) }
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

      def ours?(path)
        file = $LOAD_PATH.resolve_feature_path(path)&.last
        file&.start_with?(LIB) && File.read(file, encoding: Encoding::UTF_8).scan(EXTERNAL).flatten.all? { |feature| shipped?(feature) }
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
