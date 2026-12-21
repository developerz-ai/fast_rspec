# frozen_string_literal: true

module RSpec
  module Core
    module Formatters
      # The methods a formatter may implement; it receives those it was registered for, as in
      # `Formatters.register self, :example_passed`. Each takes one notification:
      #
      #   start, seed                                          before the first example
      #   example_group_started, example_group_finished        GroupNotification
      #   example_started, example_finished                    ExampleNotification
      #   example_passed, example_failed, example_pending      ExampleNotification or a subclass
      #   message                                              MessageNotification
      #   deprecation, deprecation_summary                     DeprecationNotification, none
      #   stop, start_dump, dump_pending, dump_failures,
      #   dump_profile, dump_summary, seed, close              in this order, after the last example
      #
      # Formatters are created with the output stream as their only argument.
      class Protocol # rubocop:disable Lint/EmptyClass -- upstream's place for this documentation
      end
    end
  end
end
