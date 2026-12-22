# frozen_string_literal: true

module RSpec
  module Core
    # Hides the lines of a backtrace that belong to the test framework, Ruby and launchers.
    class BacktraceFormatter
      LAUNCHERS = %w[/lib\d*/ruby/ bin/ exe/rspec exe/fast_rspec /lib/bundler/ /exe/bundle:].freeze
      # This gem's own files only: a project may have a lib/compat/ of its own.
      OWN_CODE = %r{#{Regexp.escape(File.expand_path('../../..', __dir__))}/(?:compat|fast_rspec)/}

      attr_accessor :exclusion_patterns, :inclusion_patterns
      attr_writer :full_backtrace

      def initialize
        @full_backtrace = false
        @exclusion_patterns = [default_exclusion]
        @inclusion_patterns = []
        # A project living under e.g. ~/bin must not have its own lines hidden.
        project_line = File.join(Dir.getwd, 'lib', 'foo.rb:13')
        @inclusion_patterns << Regexp.new(Dir.getwd) if matches?(@exclusion_patterns, project_line)
      end

      def full_backtrace?
        @full_backtrace || exclusion_patterns.empty?
      end

      def filter_gem(gem_name)
        exclusion_patterns << %r{/#{gem_name}(-[^/]+)?/}
      end

      def format_backtrace(backtrace, options = {})
        return [] unless backtrace
        return backtrace if options[:full_backtrace] || backtrace.empty?

        lines = backtrace.filter_map { |line| backtrace_line(line) }
        lines.empty? ? unfiltered_with_explanation(backtrace) : lines
      end

      def backtrace_line(line)
        Metadata.relative_path(line) unless exclude?(line)
      end

      def exclude?(line)
        !@full_backtrace && matches?(exclusion_patterns, line) && !matches?(inclusion_patterns, line)
      end

      private

      def default_exclusion
        launchers = LAUNCHERS.map { |source| Regexp.new(source) }
        launchers << Regexp.new('org/jruby/') if RUBY_PLATFORM == 'java'
        Regexp.union(RSpec::CallerFilter::IGNORE_REGEX, OWN_CODE, *launchers)
      end

      def unfiltered_with_explanation(backtrace)
        backtrace + [
          '',
          '  Showing full backtrace because every line was filtered out.',
          '  See docs for RSpec::Configuration#backtrace_exclusion_patterns and',
          '  RSpec::Configuration#backtrace_inclusion_patterns for more information.'
        ]
      end

      def matches?(patterns, line)
        patterns.any? { |pattern| pattern.match?(line) }
      end
    end
  end
end
