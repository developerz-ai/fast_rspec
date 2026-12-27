# frozen_string_literal: true

require 'pathname'

module FastRspec
  class Doctor
    # The lines that start test suites, in the project and in its CI.
    class Commands
      CI_FILES = %w[
        .github/workflows/*.{yml,yaml} .gitlab-ci.yml .circleci/config.yml .buildkite/*.yml
      ].freeze
      FILES = %w[Rakefile lib/tasks/**/*.rake Makefile Justfile Procfile* bin/*].freeze

      PARALLEL_RUNNER = /\b(?:parallel_(?:rspec|test)|turbo_tests|parallel:(?:spec|test))\b/
      # What parallel_tests does to the database of each process, and the task that does it to one.
      DATABASE_TASKS = {
        'setup' => 'db:setup', 'create' => 'db:create', 'drop' => 'db:drop', 'prepare' => 'db:test:prepare',
        'migrate' => 'db:migrate', 'rollback' => 'db:rollback', 'load_schema' => 'db:schema:load',
        'load_structure' => 'db:schema:load', 'seed' => 'db:seed', 'rake' => 'the task in its brackets'
      }.freeze
      PARALLEL_SETUP = /\bparallel:(?:#{Regexp.union(DATABASE_TASKS.keys)})\b/
      # What Rails' `parallelize` puts above its argument.
      ONE_WORKER = /\bPARALLEL_WORKERS['"]?\s*[:=]\s*['"]?[01]\b/
      # What gives one of several CI machines its part of the suite.
      DIVIDER = /(?<=\s)--only-group\b|\bknapsack(?:_pro)?\b|\bcircleci tests (?:split|run)\b/

      def initialize(root)
        @root = Pathname(root).expand_path
      end

      # Without one of the project's own that has the name.
      def parallel_runners = grep(PARALLEL_RUNNER).reject { |_, runner| @root.join('lib', "#{runner}.rb").file? }

      # [["bin/ci:2", "parallel:create", "db:create"]]
      def parallel_setups
        grep(PARALLEL_SETUP).map { |line, task| [line, task, DATABASE_TASKS.fetch(task.delete_prefix('parallel:'))] }
      end

      def one_worker = grep(ONE_WORKER).map(&:first)
      def dividers = grep(DIVIDER)

      private

      # [["bin/ci:3", "parallel_rspec"]]
      def grep(pattern)
        files.flat_map do |file|
          File.foreach(@root.join(file), encoding: 'BINARY').with_index(1).flat_map do |line, number|
            line.scan(pattern).uniq.map { |match| ["#{file}:#{number}", match] }
          end
        end
      end

      def files
        @files ||= (ci_files + Dir.glob(FILES, base: @root).sort).select { |file| @root.join(file).file? }
      end

      # CI is set up at the top of the repository. If the project is only a part of it, only the
      # files that name its directory are about it.
      def ci_files
        repository = @root.ascend.find { |directory| directory.join('.git').exist? } || @root
        found = Dir.glob(CI_FILES, base: repository).sort
        return found if repository == @root

        project = @root.relative_path_from(repository).to_s.b
        found.select { |file| repository.join(file).binread.include?(project) }
             .map { |file| repository.join(file).relative_path_from(@root).to_s }
      end
    end
  end
end
