# frozen_string_literal: true

module RSpec
  module Core
    # Everything defined by the loaded spec files, and the state of the run.
    class World
      attr_reader :example_groups, :filtered_examples, :example_group_counts_by_spec_file
      # Set to finish early, by an interrupt, an error outside of examples or `--fail-fast`.
      attr_accessor :wants_to_quit
      # Set when a spec file tried to exit.
      attr_accessor :rspec_is_quitting
      attr_accessor :non_example_failure

      def initialize(configuration = RSpec.configuration)
        @wants_to_quit = false
        @rspec_is_quitting = false
        @non_example_failure = nil
        @configuration = configuration
        configuration.world = self
        @example_groups = []
        @example_group_counts_by_spec_file = Hash.new(0)
        prepare_example_filtering
      end

      # @private
      def prepare_example_filtering
        @filtered_examples = Hash.new { |hash, group| hash[group] = filter_manager.prune(group.examples) }
      end

      def ordered_example_groups
        @configuration.ordering_registry.fetch(:global).order(@example_groups)
      end

      # @private
      def reset
        RSpec::ExampleGroups.remove_all_constants
        example_groups.clear
        @sources_by_path = @syntax_highlighter = nil
        @example_group_counts_by_spec_file = Hash.new(0)
      end

      def filter_manager = @configuration.filter_manager
      def inclusion_filter = @configuration.inclusion_filter
      def exclusion_filter = @configuration.exclusion_filter
      def reporter = @configuration.reporter

      # @private
      def record(example_group)
        @configuration.on_example_group_definition_callbacks.each { |block| block.call(example_group) }
        @example_group_counts_by_spec_file[example_group.own_metadata[:absolute_file_path]] += 1
      end

      # @private
      def registered_example_group_files = @example_group_counts_by_spec_file.keys

      # @private
      def num_example_groups_defined_in(file) = @example_group_counts_by_spec_file[file]

      # @private
      def shared_example_group_registry
        @shared_example_group_registry ||= SharedExampleGroup::Registry.new
      end

      # The number of examples that filters leave to run.
      def example_count(groups = example_groups)
        groups.flat_map(&:descendants).sum { |group| group.filtered_examples.size }
      end

      def all_example_groups = example_groups.flat_map(&:descendants)

      def all_examples = all_example_groups.flat_map(&:examples)

      # @private
      def traverse_example_group_trees_until(&block)
        example_groups.each { |group| group.traverse_tree_until(&block) }
      end

      # @private
      # `rspec file.rb:12` runs the group or example whose declaration is closest above line 12.
      def preceding_declaration_line(absolute_file_name, filter_line)
        declaration_lines[absolute_file_name]&.bsearch { |line| line <= filter_line }
      end

      # @private
      def source_from_file(path)
        require 'fast_rspec/rspec/support/source'
        (@sources_by_path ||= {})[path] ||= Support::Source.from_file(path)
      end

      # @private
      def syntax_highlighter
        @syntax_highlighter ||= Formatters::SyntaxHighlighter.new(@configuration)
      end

      # @private
      # Says which filters apply, and settles what to do when they leave nothing to run.
      def announce_filters
        fail_if_config_and_cli_options_invalid
        report_run_options
        run_all_instead if run_all_instead?
        return unless example_count.zero?

        example_groups.clear
        report_nothing_to_run unless rspec_is_quitting
      end

      # @private
      def report_filter_message(message)
        reporter.message(message) unless @configuration.silence_filter_announcements?
      end

      # @private
      def everything_filtered_message = "\nAll examples were filtered out"

      # @private
      def announce_inclusion_filter(announcements)
        announcements << "include #{inclusion_filter.description}" unless inclusion_filter.empty?
      end

      # @private
      def announce_exclusion_filter(announcements)
        announcements << "exclude #{exclusion_filter.description}" unless exclusion_filter.empty?
      end

      # What a configuration without a world talks to, while it is being set up.
      module Null
        def self.non_example_failure = nil
        def self.non_example_failure=(_); end
        def self.registered_example_group_files = []
        def self.traverse_example_group_trees_until(&_block); end # rubocop:disable Naming/BlockForwarding
        def self.example_groups = []
        def self.all_example_groups = []
      end

      private

      # Lines of groups and examples by file, last first.
      def declaration_lines
        @declaration_lines ||= example_groups.flat_map(&:declaration_locations)
                                             .group_by(&:first)
                                             .transform_values { |locations| locations.map(&:last).uniq.sort.reverse }
      end

      # Knapsack Pro, whose queue mode loads the files later, calls this by name.
      def fail_if_config_and_cli_options_invalid
        return unless @configuration.only_failures_but_not_configured?

        reporter.abort_with(
          "\nTo use `--only-failures`, you must first set `config.example_status_persistence_file_path`.", 1
        )
      end

      def report_run_options
        announcements = []
        announce_inclusion_filter(announcements)
        announce_exclusion_filter(announcements)
        return if filter_manager.empty?

        options = announcements.one? ? " #{announcements.first}" : "\n  #{announcements.join("\n  ")}"
        report_filter_message("Run options:#{options}")
      end

      def run_all_instead?
        @configuration.run_all_when_everything_filtered? && example_count.zero? && !@configuration.only_failures?
      end

      def run_all_instead
        report_filter_message("#{everything_filtered_message}; ignoring #{inclusion_filter.description}")
        filtered_examples.clear
        inclusion_filter.clear
      end

      def report_nothing_to_run
        if filter_manager.empty?
          report_filter_message('No examples found.')
        elsif exclusion_filter.empty? || inclusion_filter.empty?
          report_filter_message(everything_filtered_message)
        end
      end
    end
  end
end
