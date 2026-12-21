# frozen_string_literal: true

require 'stringio'

module RSpec
  module Rails
    # Answers the questions Rails' screenshot helper has for its Minitest test case, and prints
    # what it says about the screenshot with the example's failure rather than among the dots.
    module SystemScreenshots
      CHARS_TO_TRANSLATE = ['/', '.', ':', ',', "'", '"', ' '].freeze

      # File names are limited to 255 bytes; Rails adds a prefix and an extension.
      MAX_NAME_BYTES = 200

      # Rails keeps the screenshot's path in the test's `metadata`. In an example that name is a
      # mistake RSpec reports, so everything but Rails' one key still does.
      class Metadata
        KEY = :failure_screenshot_path

        def []=(key, value)
          key == KEY ? @path = value : refuse
        end

        def [](key)
          key == KEY && @path ? @path : refuse
        end

        def respond_to_missing?(*) = false

        def method_missing(*) = refuse

        private

        def refuse
          raise RSpec::Core::ExampleGroup::WrongScopeError,
                '`metadata` is not available from within an example (e.g. an `it` block) or from constructs ' \
                'that run in the scope of an example (e.g. `before`, `let`, etc). It is only available on an ' \
                'example group (e.g. a `describe` or `context` block)'
        end
      end

      def metadata
        @metadata ||= Metadata.new
      end

      # Failures an `aggregate_failures` block is still collecting count as well.
      def passed?
        return false if RSpec.current_example.exception

        aggregator = RSpec::Support.failure_notifier
        return true unless aggregator.respond_to?(:other_errors)

        aggregator.failures.empty? && aggregator.other_errors.empty?
      end

      # Skipping an example is no failure to begin with.
      def skipped? = false

      # Becomes the file name. Two examples may read the same, hence the number.
      def method_name
        @method_name ||= begin
          words = "#{self.class.name.underscore}_#{RSpec.current_example.description.underscore}"
          name = words.tr(CHARS_TO_TRANSLATE.join, '_').byteslice(0, MAX_NAME_BYTES).scrub('')
          "#{name}_#{rand(1000)}"
        end
      end

      def before_teardown
        return super if passed?

        output = $stdout
        $stdout = StringIO.new
        begin
          super
        ensure
          RSpec.current_example.metadata[:extra_failure_lines] = $stdout.string.lines
          $stdout = output
        end
      end
    end
  end
end
