# frozen_string_literal: true

module SimpleCov
  module Configuration
    # Which files are reported, and in which groups.
    module Filters
      attr_writer :filters

      def filters = @filters ||= []

      # Leaves out the files that match a String (a file or directory name), Regexp, block or Filter.
      def skip(filter_argument = nil, &filter_proc)
        filters << parse_filter(filter_argument, filter_proc)
      end

      def add_filter(filter_argument = nil, &filter_proc)
        example = filter_proc ? 'SimpleCov.skip { ... }' : "SimpleCov.skip #{filter_argument.inspect}"
        replacement = '`SimpleCov.skip` (same arguments, but a string now matches whole path names). ' \
                      "Example: `#{example}`"
        Deprecation.replaced('add_filter', replacement)
        filters << build_legacy_filter(filter_argument, filter_proc)
      end

      # True when a filter was added with this very argument.
      def remove_filter(filter_argument)
        !filters.reject! do |filter|
          filter.respond_to?(:filter_argument) && filter.filter_argument.eql?(filter_argument)
        end.nil?
      end

      def clear_filters = @filters = []
      alias no_default_skips clear_filters

      # Only files matching one of these are reported. What a glob finds is, even if nothing loads it.
      def cover(*matchers, &block)
        matchers.each { |matcher| cover_filters << parse_cover(matcher) }
        cover_filters << BlockFilter.new(block) if block
        cover_filters
      end

      def cover_filters = @cover_filters ||= []

      def cover_globs = globs_in(cover_filters)

      # Files matching the glob are reported even when nothing loads them; nil turns it off.
      def track_files(glob)
        Deprecation.warn("`SimpleCov.track_files` is deprecated. #{track_files_replacement_hint(glob)}")
        @tracked_files = glob
      end

      def track_files_replacement_hint(glob)
        return 'Replace with `SimpleCov.cover_filters.clear` — clearing the inclusion list.' if glob.nil?

        "Replace with `SimpleCov.cover #{glob.inspect}` — `cover` includes unloaded files on disk " \
          '(the historical `track_files` behavior) and also restricts the report to the matching set. ' \
          "If you want to keep additional files outside #{glob.inspect} in the report, pass every " \
          "directory you care about, e.g. `cover #{glob.inspect}, \"app/**/*.rb\"`."
      end

      def tracked_files = defined?(@tracked_files) ? @tracked_files : nil

      def groups = @groups ||= {}
      alias default_groups groups

      def groups=(groups)
        @groups = GroupNames.validate!(groups.transform_keys { |name| GroupNames.normalize(name) })
      end

      def group(group_name, filter_argument = nil, &filter_proc)
        filter = parse_filter(filter_argument, filter_proc)
        groups.merge!(GroupNames.validate!({ GroupNames.normalize(group_name) => filter }))
        filter
      end

      def add_group(group_name, filter_argument = nil, &filter_proc)
        example = filter_proc ? "#{group_name.inspect} { ... }" : "#{group_name.inspect}, #{filter_argument.inspect}"
        Deprecation.replaced('add_group', '`SimpleCov.group` (same arguments, but a string now matches ' \
                                          "whole path names). Example: `SimpleCov.group #{example}`")
        filter = build_legacy_filter(filter_argument, filter_proc)
        groups.merge!(GroupNames.validate!({ GroupNames.normalize(group_name) => filter }))
        filter
      end

      private

      def parse_filter(filter_argument, filter_proc)
        filter = filter_argument || filter_proc
        raise ArgumentError, 'Please specify either a filter or a block to filter with' unless filter

        Filter.build_filter(filter)
      end

      # The old names take the old substring rule for strings; blocks and other types are unchanged.
      def build_legacy_filter(filter_argument, filter_proc)
        filter = filter_argument || filter_proc
        raise ArgumentError, 'Please specify either a filter or a block to filter with' unless filter

        filter.is_a?(String) ? LegacyStringFilter.new(filter) : Filter.build_filter(filter)
      end

      def parse_cover(matcher)
        Filter.build_filter(matcher, string_filter: GlobFilter)
      rescue ConfigurationError
        raise ConfigurationError, "Unsupported `cover` argument #{matcher.inspect}; expected a String glob, " \
                                  'Regexp, Proc, SimpleCov::Filter, or Array of those.'
      end

      def globs_in(filters)
        filters.flat_map do |filter|
          case filter
          when GlobFilter then [filter.filter_argument]
          when ArrayFilter then globs_in(filter.filter_argument)
          else []
          end
        end
      end
    end
  end
end
