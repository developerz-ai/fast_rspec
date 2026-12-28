# frozen_string_literal: true

module FastRspec
  class Doctor
    # Files whose first line has to load ours, or upstream's gems come first. `bundle` is what is left without the
    # replaced gems.
    class FirstLines
      # Those that tests may load without a line that says so, as with `ruby -r`.
      NAMED_HELPERS = '{,*/,*/*/}test/{test_helper,helper,minitest_helper}.rb'
      RAKE_FILES = %w[Rakefile lib/tasks/**/*.rake].freeze
      # What can start RSpec other than our command, which puts ours first.
      RSPEC_FILES = [*RAKE_FILES, 'spec/**/*_spec.rb'].freeze
      # What can load a helper in spec/.
      SPEC_LOADERS = %w[.rspec{,-local} Rakefile lib/tasks/**/*.rake spec/**/*.rb].freeze
      RSPEC_AUTORUN = %r{^\s*require ['"]rspec/autorun['"]}
      RSPEC_TASK = %r{^\s*require ['"]rspec/core/rake_task['"]}
      # The task that loads Minitest ahead of the test files, unless its `test_prelude` says otherwise.
      MINITEST_TASK = /^(?!.*#).*\bMinitest::TestTask\b/

      COVERAGE_LOADERS = %w[.rspec Rakefile bin/* config/**/*.rb {features,spec,test}/**/*.rb].freeze

      # `tests` are the test files by framework.
      def initialize(project, bundle, tests, starts_over:)
        @project = project
        @bundle = bundle
        @tests = tests
        @starts_over = starts_over
        @order = LoadOrder.new(project, bundle, starts_over: starts_over)
      end

      # The files that load upstream's gem, by its name.
      def misled
        return {} if @bundle.ahead.empty?

        found = [*minitest_files, *rspec_files].uniq.filter_map { |file| @order.misled(file) }
        found.uniq.group_by(&:first).transform_values { |loads| loads.map(&:last).sort }
      end

      # The files with the task that loads upstream's Minitest.
      def minitest_tasks
        return [] unless @bundle.ahead.include?('minitest')
        return [] if @starts_over && minitest_files.any? { |file| @order.of(file).include?(:ours) }

        files(RAKE_FILES).select do |file|
          read(file).match?(MINITEST_TASK) && !read(file).include?('test_prelude')
        end
      end

      # The files with a task that starts upstream's `rspec`, which then starts over with ours. In a Rails app ours are
      # loaded by then.
      def rspec_tasks_that_start_twice
        return [] unless @starts_over && !@project.rails? && @bundle.ahead.include?('rspec-core') && helper_loads_ours?

        files(RAKE_FILES).select { |file| read(file).match?(RSPEC_TASK) && @order.of(file).first != :ours }
      end

      # Upstream's gem reads .simplecov when Bundler.require loads it. Ours loads with the first mention.
      def coverage_never_started?
        files('.simplecov').any? { |file| read(file).match?(/^[^#\n]*\bstart\b/) } &&
          files(COVERAGE_LOADERS).none? { |file| read(file).match?(/^[^#\n]*simplecov/i) }
      end

      def coverage_helpers = files(HELPERS)

      # What that first line has to load, or the first two.
      def coverage_features = @bundle.ahead.include?('simplecov') ? %w[fast_rspec simplecov] : %w[simplecov]

      def helper_loads_ours?
        files('spec/*.rb').any? { |file| read(file).match?(LoadOrder::LOADS_OURS) && loaded?(file) }
      end

      private

      def files(patterns) = @project.files(patterns)
      def read(file) = @project.read(file)
      def minitest_files = files(NAMED_HELPERS) + @tests.fetch('minitest', [])

      # Those that start upstream's framework by themselves. For its Rake task a helper that loads ours is enough.
      def rspec_files
        starts = helper_loads_ours? ? RSPEC_AUTORUN : Regexp.union(RSPEC_AUTORUN, RSPEC_TASK)
        files(RSPEC_FILES).select { |file| read(file).match?(starts) }
      end

      # What no other file mentions is a leftover.
      def loaded?(helper)
        return true if helper.match?(HELPER)

        name = File.basename(helper, '.rb').b
        (files(SPEC_LOADERS) - [helper]).any? { |file| read(file).include?(name) }
      end
    end
  end
end
