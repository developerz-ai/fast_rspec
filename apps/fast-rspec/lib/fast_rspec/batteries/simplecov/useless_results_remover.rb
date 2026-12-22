# frozen_string_literal: true

require 'fast_rspec/batteries/simplecov/namespace'

module SimpleCov
  # Coverage measures everything Ruby loads; only the project's own files matter.
  module UselessResultsRemover
    class << self
      def call(coverage_result) = coverage_result.select { |path, _coverage| inside_root?(path) }

      # Case is ignored because file systems may.
      def inside_root?(path) = root_pattern.match?(path)

      private

      def root_pattern
        root = ::SimpleCov.root
        return @root_pattern if @root == root

        @root = root
        @root_pattern = /\A#{Regexp.escape(root.chomp(File::SEPARATOR))}#{File::SEPARATOR}/i
      end
    end
  end
end
