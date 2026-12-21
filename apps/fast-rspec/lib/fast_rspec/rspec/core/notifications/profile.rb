# frozen_string_literal: true

module RSpec
  module Core
    module Notifications
      # The slowest examples and groups, for `--profile`.
      class ProfileNotification
        attr_reader :duration, :examples, :number_of_examples

        def initialize(duration, examples, number_of_examples, example_groups)
          @duration = duration
          @examples = examples
          @number_of_examples = number_of_examples
          @example_groups = example_groups
        end

        def slowest_examples
          @slowest_examples ||= examples.sort_by { |example| -example.execution_result.run_time }
                                        .first(number_of_examples)
        end

        def slow_duration
          @slow_duration ||= slowest_examples.sum(0.0) { |example| example.execution_result.run_time }
        end

        # Of the whole run, spent in the slowest examples.
        def percentage
          @percentage ||= begin
            share = slow_duration / duration
            format('%.1f', (share.nan? ? 0.0 : share) * 100)
          end
        end

        # [location, timings] pairs; there is nothing to compare with fewer than two groups.
        def slowest_groups
          @slowest_groups ||= @example_groups.size > 1 ? rank_groups : {}
        end

        private

        def rank_groups
          @example_groups.each_value { |data| data[:average] = data[:total_time].to_f / data[:count] }
          @example_groups.sort_by { |_group, data| -data[:average] }
                         .first(number_of_examples)
                         .map { |group, data| [group.location, data] }
        end
      end
    end
  end
end
