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

      # Or those in a variable or a list, whatever is in it. The names may be on the next lines.
      LOADS_PLUGINS = /^[^#\n]*\bMinitest\.load(?:_plugins\b|[ (][\s(\\]*[^\s(\\:'"])/
      LOADS_BY_NAME = /^[^#\n]*\bMinitest\.load[ (][\s(\\]*((?:[:'"]\w+['"]?[,\s\\]*)+)/
      REGISTERS = /\bMinitest\.(?:register_plugin|load)\b/
      # Rails loads its own.
      KNOWN = [*BUILT_IN, 'fast_rspec', 'railties'].freeze

      # `sources` has the text of the suite's files by name, `helper` is the one that all tests load.
      def initialize(bundle, sources, helper: 'test/test_helper.rb')
        @bundle = bundle
        @sources = sources
        @helper = helper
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

        loaded = @sources.each_value.flat_map { |text| text.scan(LOADS_BY_NAME).join(' ').scan(/\w+/) }
        gems = plugins.reject { |_, path| (plugin_names(path) - loaded).empty? }.map(&:first).uniq - KNOWN
        gems.reject! { |gem| registers_itself?(gem) }
        return if gems.empty?

        "Minitest 6 does not load plugins by itself, and nothing here does it for #{gems.sort.join(', ')}: " \
          "add `Minitest.load_plugins` to #{@helper}"
      end

      def plugins = @bundle.load_path.select { |_, path| plugin_names(path).any? }

      def plugin_names(path)
        Dir.glob('minitest/*_plugin.rb', base: path).map { |file| File.basename(file, '_plugin.rb') }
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
