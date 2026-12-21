# frozen_string_literal: true

module RSpec
  module Core
    # One level of shared group inclusion, shown with failures inside shared examples.
    class SharedExampleGroupInclusionStackFrame
      NONE = [].freeze
      private_constant :NONE

      attr_reader :shared_group_name, :inclusion_location

      class << self
        # Innermost first, like a Ruby backtrace.
        def current_backtrace
          stack.empty? ? NONE : stack.reverse
        end

        def with_frame(name, location)
          current = stack
          if current.any? { |frame| frame.shared_group_name == name }
            raise ArgumentError, "can't include shared examples recursively"
          end

          current << new(name, location)
          begin
            yield
          ensure
            current.pop
          end
        end

        private

        def stack
          RSpec::Support.thread_local_data[:shared_example_group_inclusions] ||= []
        end
      end

      def initialize(shared_group_name, inclusion_location)
        @shared_group_name = shared_group_name
        @inclusion_location = inclusion_location
      end

      def formatted_inclusion_location
        @formatted_inclusion_location ||=
          RSpec.configuration.backtrace_formatter.backtrace_line(inclusion_location.sub(/(:\d+):in .+$/, '\1'))
      end

      def description
        @description ||= "Shared Example Group: #{shared_group_name.inspect} " \
                         "called from #{formatted_inclusion_location}"
      end
    end
  end
end
