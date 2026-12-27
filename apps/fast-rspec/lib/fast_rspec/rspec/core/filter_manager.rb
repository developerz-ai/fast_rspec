# frozen_string_literal: true

module RSpec
  module Core
    autoload :FileSelection, 'fast_rspec/rspec/core/filter_manager/file_selection'

    # Holds what to run (inclusions) and what to leave out (exclusions), and applies both.
    class FilterManager
      attr_reader :exclusions, :inclusions

      def initialize
        @exclusions = ExclusionRules.new
        @inclusions = InclusionRules.new
        @exclusions.opposite = @inclusions
        @inclusions.opposite = @exclusions
      end

      # From `rspec path/to/file.rb:37:87`.
      def add_location(file_path, line_numbers)
        add_file_scoped(:locations, File.expand_path(file_path), line_numbers)
      end

      # From `rspec path/to/file.rb[1:5,1:6]`.
      def add_ids(rerun_path, scoped_ids)
        add_file_scoped(:ids, Metadata.relative_path(File.expand_path(rerun_path)), scoped_ids)
      end

      def empty? = inclusions.empty? && exclusions.empty?

      def prune(examples)
        # The list itself, not a copy: a group that ran while it was empty runs the examples it gets later. The suites
        # of RSpec's extensions, such as rspec-retry, do that.
        return examples if examples.empty?

        examples = examples.reject { |example| !example.tag(:if, true) || example.tag(:unless) }
        return examples if examples.empty? || empty?
        return examples.select { |example| inclusions.include_example?(example) } if inclusions.standalone?

        select_by_files_and_rules(examples)
      end

      def exclude(rules) = exclusions.add(rules)

      def exclude_only(rules) = exclusions.use_only(rules)

      def exclude_with_low_priority(rules) = exclusions.add_with_low_priority(rules)

      def include(rules) = inclusions.add(rules)

      def include_only(rules) = inclusions.use_only(rules)

      def include_with_low_priority(rules) = inclusions.add_with_low_priority(rules)

      private

      def select_by_files_and_rules(examples)
        selection = inclusions.file_selection
        unscoped = inclusions.without_file_scoped_rules
        examples.select do |example|
          selected = selection.verdict_on(example)
          selected.nil? ? !exclusions.include_example?(example) && unscoped.include_example?(example) : selected
        end
      end

      def add_file_scoped(key, path, values)
        by_path = inclusions.delete(key) || Hash.new { |hash, missing| hash[missing] = [] }
        by_path[path].concat(values)
        inclusions.add(key => by_path)
      end
    end

    # A set of metadata filters. Adding a rule on one side removes it from the opposite side.
    class FilterRules
      PROC_HEX_NUMBER = /0x[0-9a-f]+@?/
      PROJECT_DIR = File.expand_path('.')

      attr_accessor :opposite
      attr_reader :rules

      def initialize(rules = {})
        @rules = rules
      end

      def add(updated)
        updated.each do |key, value|
          @rules[key] = value
          opposite.delete(key)
        end
      end

      # Used for defaults, which must not override what is already there on either side.
      def add_with_low_priority(updated)
        merged = updated.merge(@rules)
        @rules.replace(merged.reject { |key, value| opposite.rules.key?(key) && opposite[key] == value })
      end

      def use_only(updated)
        updated.each_key { |key| opposite.delete(key) }
        @rules.replace(updated)
      end

      def clear = @rules.clear

      def delete(key) = @rules.delete(key)

      def fetch(...) = @rules.fetch(...)

      def [](key) = @rules[key]

      def empty? = @rules.empty?

      def each_pair(&) = @rules.each_pair(&)

      def description
        @rules.inspect.gsub(PROC_HEX_NUMBER, '').gsub(PROJECT_DIR, '.').gsub(' (lambda)', '')
      end

      def include_example?(example)
        return false unless @rules.any? { |key, _value| example.tag?(key) }

        MetadataFilter.apply?(:any?, @rules, example.metadata)
      end
    end

    ExclusionRules = FilterRules

    # Inclusions also hold `-e`/`-E`, which replaces every other filter while it is present.
    class InclusionRules < FilterRules
      FILE_SCOPED = %i[locations ids].freeze

      def add(rules)
        @file_selection = nil
        apply_standalone_filter(rules) || super
      end

      def add_with_low_priority(rules)
        @file_selection = nil
        apply_standalone_filter(rules) || super
      end

      def use_only(rules)
        @file_selection = nil
        super
      end

      def clear
        @file_selection = nil
        super
      end

      def delete(key)
        @file_selection = nil
        super
      end

      def include_example?(example)
        @rules.empty? || super
      end

      def standalone? = standalone_filter?(@rules)

      # @private
      # Looked up for every group, and possibly large: a bisect selects thousands of ids. Built
      # again only after the rules change.
      def file_selection
        @file_selection ||= FileSelection.new(*FILE_SCOPED.map { |key| @rules.fetch(key) { {} } })
      end

      # @private
      def without_file_scoped_rules = self.class.new(@rules.except(*FILE_SCOPED))

      private

      def apply_standalone_filter(updated)
        return true if standalone?
        return false unless standalone_filter?(updated)

        @rules.replace(updated)
        opposite.clear
        true
      end

      def standalone_filter?(rules) = rules.key?(:full_description)
    end
  end
end
