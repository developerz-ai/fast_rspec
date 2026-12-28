# frozen_string_literal: true

module FastRspec
  class Doctor
    # What a run would use here, and what is worth a word although there is nothing to be done about it.
    class Overview
      # The last call decides for every class, also when it is made in a single one.
      PARALLELIZE = /^\s*parallelize\b/
      ONE_AT_A_TIME = /^\s*parallelize[ (]\s*workers:\s*[01]\b/

      # `suite_files` has the test files by framework.
      def initialize(project, suite_files, commands)
        @project = project
        @suite_files = suite_files
        @commands = commands
      end

      def lines = [environment, '', *suites, *minitest_specs, *clashes, *serial_ci, *divided_ci, *unread_gemfile]

      # A project without tests has nothing left of another stack, and everything ahead of it.
      def next_step
        return "Nothing left to do#{' outside of the Gemfile' if unread_gemfile.any?}." if @suite_files.any?
        return 'Nothing left to do but to write the first test.' if @project.files('spec/*_helper.rb').any?

        gems = gems_with_tests
        if gems.any?
          return "Nothing left to do here. The tests are in #{@project.some(gems)}: run the doctor there too."
        end

        rspec = @project.rails? ? 'bin/rails generate rspec:install' : "#{'bundle exec ' if gemfile?}rspec --init"
        minitest = @project.files('test/test_helper.rb').any? ? 'is there for Minitest' : 'is where Minitest begins'
        "No tests yet: `#{rspec}` sets up RSpec, test/test_helper.rb #{minitest}."
      end

      private

      # The directories of a repository with several gems, which often have one Gemfile together.
      def gems_with_tests = @project.files('*/{spec,test}/**/*_{spec,test}.rb').map { |file| file[%r{\A[^/]+}] }.uniq

      def environment
        "fast_rspec #{VERSION} on #{RUBY_ENGINE} #{RUBY_ENGINE_VERSION}: #{workers(FastRspec.configuration)}"
      end

      # One runs the tests in the process that is there, whatever the pool.
      def workers(config)
        if config.workers > 1
          return "#{config.workers} workers (#{config.pool == :fork ? 'forked processes' : 'threads'})"
        end
        return '1 worker, as asked for' if config.workers_forced?

        return '1 worker, because TEST_ENV_NUMBER or PARALLEL_TEST_GROUPS is set' if config.divided?

        '1 worker, because there is one CPU to use'
      end

      def suites
        found = @suite_files.map do |name, tests|
          directories = tests.map { |file| file[%r{\A\w+/}] }.uniq.join(' and ')
          "  #{name.ljust(8)}  #{directories}, #{tests.size} #{tests.one? ? 'file' : 'files'}#{serial_note(name)}"
        end
        found.empty? ? ['  no *_spec.rb in spec/ and no *_test.rb in test/'] : found
      end

      # Without a call the classes run in workers of ours. Rails leaves the choice to the suite, and so do we.
      def serial_note(name)
        return unless name == 'minitest' && @project.rails?

        line = @project.files('test/**/*.rb').filter_map { |file| @project.place(file, ONE_AT_A_TIME) }.first
        ", one at a time: `parallelize(workers: 1)` in #{line} holds for the whole run, not for one class" if line
      end

      # Our command goes by the directory.
      def minitest_specs
        return [] unless @suite_files.fetch('minitest', []).any? { |file| file.start_with?('spec/') }

        ['  what is in spec/ is for Minitest: start it with `bundle exec minitest spec` or a Rake task. ' \
         '`fast_rspec` would take it for RSpec']
      end

      # Runs remember them, but only in a log.
      def clashes
        apart = Runner::RuntimeLog.local(@project.root).to_h.select { |_, entry| entry.apart.to_i.positive? }
        return [] if apart.empty?

        files = @project.some(apart.keys.map(&:file).uniq.sort)
        ["  these run apart from the others, as something in them failed beside those and passed alone: #{files}. " \
         'Give each test a file, a directory or a port of its own']
      end

      # Nothing but this call of Rails' reads the variable.
      def parallelized? = @project.files('test/**/*.rb').any? { |file| @project.read(file).match?(PARALLELIZE) }

      def serial_ci
        return [] unless @project.rails? && parallelized?

        @commands.one_worker.map { |line| "  #{line} sets PARALLEL_WORKERS to 1: Rails tests run one at a time there" }
      end

      # Nothing is wrong with it.
      def divided_ci
        @commands.dividers.uniq(&:last).map do |line, tool|
          "  #{line} divides the suite with #{tool}: `fast_rspec --partition` can do that, see #{Runner::Timings::GUIDE}"
        end
      end

      def gemfile? = @project.files(%w[Gemfile gems.rb]).any?

      def unread_gemfile
        return [] if defined?(::Bundler) || !gemfile?

        ['  the Gemfile was not looked at: `bundle exec fast_rspec doctor` does. If fast_rspec is not in it yet, ' \
         '`fast_rspec doctor --fix` adds it']
      end
    end
  end
end
