# frozen_string_literal: true

module RSpec
  module Mocks
    module Matchers
      # Checks a spy afterwards: builds the expectation `receive` would have set up and runs the
      # recorded messages through it.
      class HaveReceived
        include Matcher

        COUNT_CONSTRAINTS = %i[exactly at_least at_most times time once twice thrice].freeze
        CONSTRAINTS = [*COUNT_CONSTRAINTS, :with, :ordered].freeze
        private_constant :COUNT_CONSTRAINTS, :CONSTRAINTS

        def initialize(method_name, &block)
          @method_name = method_name
          @block = block
          @constraints = []
          @subject = nil
        end

        # Without ruby2_keywords, so `with` takes keywords and an options hash for each other: spies
        # are not strict about it.
        CONSTRAINTS.each do |name|
          define_method(name) do |*args|
            @constraints << [name, args]
            self
          end
        end

        def matcher_name = 'have_received'

        def matches?(subject, &block)
          @subject = subject
          @block ||= block
          @expectation = build_expectation
          satisfied?
        end

        def does_not_match?(subject)
          @subject = subject
          constraint = @constraints.map(&:first).find { |name| COUNT_CONSTRAINTS.include?(name) }
          Mocks.error_generator.raise_cant_constrain_count_for_negated_have_received_error(constraint) if constraint
          @expectation = build_expectation.never
          satisfied?
        end

        def failure_message
          Support.with_failure_notifier(proc { |error, _opts| return error.message }) { report_failure }
        end
        alias failure_message_when_negated failure_message

        def description = (@expectation ||= build_expectation).description_for('have received')

        def setup_expectation(subject, &)
          report_failure unless matches?(subject, &)
        end

        def setup_negative_expectation(subject, &)
          report_failure unless does_not_match?(subject, &)
        end

        def setup_allowance(_subject) = disallow('allow', ' as it would have no effect')
        def setup_any_instance_allowance(_subject) = disallow('allow_any_instance_of')
        def setup_any_instance_expectation(_subject) = disallow('expect_any_instance_of')
        def setup_any_instance_negative_expectation(_subject) = disallow('expect_any_instance_of')

        private

        def disallow(type, reason = '')
          Mocks.error_generator.raise_have_received_disallowed(type, reason)
        end

        def proxy = Mocks.space.proxy_for(@subject)

        def build_expectation
          expectation = proxy.build_expectation(@method_name)
          @constraints.each { |name, args| expectation.__send__(name, *args) }
          expectation
        end

        def satisfied?
          proxy.ensure_implemented(@method_name)
          proxy.replay_received_message_on(@expectation, &@block)
          @expectation.expected_messages_received? && @expectation.ensure_expected_ordering_received!
        end

        def report_failure
          proxy.check_for_unexpected_arguments(@expectation)
          @expectation.generate_error
        end
      end
    end
  end
end
