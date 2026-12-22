# frozen_string_literal: true

module FastRspec
  module Isolation
    # What the user's `parallelize_setup` blocks take care of. The frontend runs those blocks in
    # every worker, so a resource they set up is theirs and must not be configured twice.
    module ParallelizeSetup
      class << self
        # The same by the name it has in minitest-parallel_fork, which keeps one block.
        attr_accessor :after_parallel_fork

        def mentions?(pattern) = sources.any? { |source| source.match?(pattern) }

        private

        def sources
          [*rails_hooks, *after_parallel_fork].filter_map do |hook|
            path, line = hook.source_location
            # Rails registers a hook of its own to create databases.
            block_source(path, line) if path && !path.end_with?('active_record/test_databases.rb') && File.file?(path)
          end
        end

        def rails_hooks
          return [] unless defined?(::ActiveSupport::Testing::Parallelization)

          ::ActiveSupport::Testing::Parallelization.after_fork_hooks
        end

        # From the block's first line to the line that closes it, judged by indentation.
        def block_source(path, line)
          first, *rest = File.readlines(path).drop(line - 1)
          return first if first.match?(/(\bend|\})\s*\z/)

          indent = first[/\A\s*/]
          first + rest.take_while { |text| !text.match?(/\A#{indent}(end|\})/) }.join
        end
      end
    end
  end
end
