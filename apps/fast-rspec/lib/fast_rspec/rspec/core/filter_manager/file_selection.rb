# frozen_string_literal: true

module RSpec
  module Core
    # What `file.rb:12` and `file.rb[1:2]` select, indexed so that asking about an example
    # costs the same however many were given.
    class FileSelection
      def initialize(lines_by_file, ids_by_file)
        @ids = ids_by_file.transform_values { |ids| index(ids) }.reject { |_file, ids| ids.empty? }
        @lines = lines_by_file.reject { |_file, lines| lines.empty? }
        @declarations = {}
        @absolute_paths = {}
      end

      # Whether to run the example, or nil if nothing was selected in the example's file, so that other filters decide.
      def verdict_on(example)
        return if @ids.empty? && @lines.empty?

        path = example.example_group.own_metadata[:rerun_file_path]
        ids = @ids[path]
        selected_by_line = @lines.key?(@absolute_paths[path] ||= File.expand_path(path))
        return unless ids || selected_by_line

        (ids && selected_id?(ids, example)) || (selected_by_line && selected_line?(example))
      end

      private

      def index(values) = values.to_h { |value| [value, true] }

      # Selecting a group selects everything in it, and "1:2" is the group of "1:2:3".
      def selected_id?(ids, example)
        scoped_id = example.id[/\[(.*)\]\z/, 1]
        while scoped_id
          return true if ids.key?(scoped_id)

          scoped_id = scoped_id[/\A(.*):/, 1]
        end
        false
      end

      def selected_line?(example)
        Metadata.ascend(example.metadata).any? do |hash|
          file, line = Metadata.location_tuple_from(hash)
          @lines.key?(file) && declarations_in(file).key?(line)
        end
      end

      # A given line stands for the closest declaration at or above it.
      def declarations_in(file)
        @declarations[file] ||= index(
          @lines[file].filter_map { |line| RSpec.world.preceding_declaration_line(file, line) }
        )
      end
    end
  end
end
