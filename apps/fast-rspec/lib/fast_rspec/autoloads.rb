# frozen_string_literal: true

require 'rbconfig'

module FastRspec
  # TruffleRuby shows a class to other threads while one thread is still autoloading its file,
  # so they can find it without the constants the file defines further down (MRI and JRuby
  # make them wait). Before threads start, it loads what our libraries leave for later.
  #
  # A file that requires a gem Ruby does not ship stays unloaded: loading it would load that
  # gem (mocha, rake, ...), which the suite may never use.
  module Autoloads
    ROOTS = %i[RSpec Minitest FastRspec VCR WebMock FactoryBot Faker DatabaseCleaner SimpleCov].freeze
    RUBY_DIRS = RbConfig::CONFIG.values_at('rubylibdir', 'rubyarchdir').freeze
    EXTERNAL = /^\s*require ['"]([^'"]+)['"]/
    NAME = Module.instance_method(:name) # some of ours define a `name` of their own

    class << self
      def needed? = RUBY_ENGINE == 'truffleruby'

      def settle!
        seen = {}.compare_by_identity
        ROOTS.each { |root| settle(Object.const_get(root), seen) if Object.const_defined?(root, false) }
      end

      private

      def settle(mod, seen)
        return if seen.key?(mod)

        seen[mod] = true
        mod.constants(false).each do |name|
          path = mod.autoload?(name, false)
          next if path && !ours?(path)

          value = mod.const_get(name, false)
          settle(value, seen) if value.is_a?(Module) && NAME.bind_call(value)&.start_with?("#{NAME.bind_call(mod)}::")
        end
      end

      def ours?(path)
        file = $LOAD_PATH.resolve_feature_path(path)&.last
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
