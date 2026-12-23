# frozen_string_literal: true

require 'fast_rspec/batteries/simplecov/namespace'

module SimpleCov
  # Coverage measures everything Ruby loads; only the project's own files matter.
  module UselessResultsRemover
    class << self
      def call(coverage_result) = coverage_result.select { |path, _coverage| inside_root?(path) }

      # Case is ignored because file systems may.
      def inside_root?(path) = root_regex.match?(path)

      def root_regex
        root = ::SimpleCov.root
        return @root_regex if @root == root

        @root = root
        @root_regex = /\A#{Regexp.escape(root.chomp(File::SEPARATOR))}#{File::SEPARATOR}/i
      end

      def root_regx
        Deprecation.warn('`SimpleCov::UselessResultsRemover.root_regx` is deprecated. Replace with `root_regex`.')
        root_regex
      end
    end
  end
end
