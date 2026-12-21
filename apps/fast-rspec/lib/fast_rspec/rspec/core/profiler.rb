# frozen_string_literal: true

module RSpec
  module Core
    # Times top-level groups for `--profile`.
    class Profiler
      NOTIFICATIONS = %i[example_group_started example_group_finished example_started].freeze

      attr_reader :example_groups

      def initialize
        @example_groups = Hash.new { |groups, group| groups[group] = { count: 0 } }
      end

      def example_group_started(notification)
        group = notification.group
        return unless group.top_level?

        @example_groups[group].update(start: Core::Time.now, description: group.top_level_description)
      end

      def example_group_finished(notification)
        group = notification.group
        return unless group.top_level?

        entry = @example_groups[group]
        entry[:total_time] = Core::Time.now - entry[:start] if entry.key?(:start)
      end

      def example_started(notification)
        @example_groups[notification.example.example_group.parent_groups.last][:count] += 1
      end
    end
  end
end
