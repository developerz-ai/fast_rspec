# frozen_string_literal: true

module FastRspec
  class Doctor
    # What a suite written for Minitest 5 has to change for 6, whose behaviour ours has unless an
    # older one is in the bundle. Both changes fail late or not at all: a missing method in the
    # middle of a test, a plugin that never speaks up.
    class MinitestSix
      WAY_BACK = "`gem 'minitest', '~> 5', require: false`"

      # `x.must_equal y`, unless the line wraps x in `_()`, `value()` or `expect()`. One that starts
      # with the end of something longer, `}.must_raise`, does not show which it is.
      GLOBAL_EXPECTATION = /
        ^(?!\s*(?:\#|[)}\].]|end\b))
        (?!.*\b(?:_|value|expect)\s*[({])
        .*\.(?:(?:must|wont)_(?:be|equal|include|match|output|raise|respond_to|throw)|path_(?:must|wont)_exist)
      /x

      LOADS_PLUGINS = /\bMinitest\.load_plugins\b/
      LOADS_NAMED = /\bMinitest\.load\s*\(?\s*[:'"]([\w-]+)/
      REGISTERS = /\bMinitest\.(?:register_plugin|load)\b/
      # Rails loads its own.
      KNOWN = [*BUILT_IN, 'fast_rspec', 'railties'].freeze

      # `sources` has the text of the suite's files by name.
      def initialize(bundle, sources)
        @bundle = bundle
        @sources = sources
      end

      def findings
        return [] if (@bundle.major('minitest') || 6) < 6 || !minitest?

        [global_expectations, silent_plugins].compact
      end

      private

      def minitest?
        @sources.any? { |file, text| file.start_with?('test/') || text.match?(/^\s*require ['"]minitest\b/) }
      end

      def global_expectations
        return if @bundle.versions.key?('minitest-global_expectations')

        files = @sources.select { |_, text| text.match?(GLOBAL_EXPECTATION) }.keys
        return if files.empty?

        "Minitest 6 has `_(x).must_equal y`, but no `x.must_equal y`, which #{files.size} " \
          "#{files.size == 1 ? 'file uses' : 'files use'} (#{files.first}). Change them, or go back with #{WAY_BACK}"
      end

      def silent_plugins
        return if @sources.each_value.any? { |text| text.match?(LOADS_PLUGINS) }

        gems = plugins.map(&:first).uniq - KNOWN
        named = @sources.each_value.flat_map { |text| text.scan(LOADS_NAMED).flatten }
        gems.reject! { |gem| plugin_names(gem).all? { |name| named.include?(name) } }
        gems.reject! { |gem| registers_itself?(gem) }
        return if gems.empty?

        "Minitest 6 does not load plugins by itself, and nothing here does it for #{gems.sort.join(', ')}: " \
          'add `Minitest.load_plugins` to test/test_helper.rb'
      end

      def plugins = @bundle.load_path.select { |_, path| Dir.glob('minitest/*_plugin.rb', base: path).any? }

      def plugin_names(gem)
        plugins.select { |name, _| name == gem }.flat_map do |_, path|
          Dir.glob('minitest/*_plugin.rb', base: path).map { |file| File.basename(file, '_plugin.rb') }
        end
      end

      # As minitest-reporters does since 1.8, once the suite requires it.
      def registers_itself?(gem)
        required = @sources.each_value.any? do |text|
          text.scan(REQUIRE).flatten.any? { |feature| @bundle.provider(feature) == gem }
        end
        required && plugins.any? do |name, path|
          name == gem && Dir.glob("#{path}/**/*.rb").any? { |file| File.binread(file).match?(REGISTERS) }
        end
      end
    end
  end
end
