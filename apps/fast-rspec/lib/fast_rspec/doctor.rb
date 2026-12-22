# frozen_string_literal: true

module FastRspec
  # `fast_rspec doctor`: what a run would use here, and what is left of the stack fast_rspec
  # replaces. It only reads. The exit code says whether anything is left to do.
  class Doctor
    BUILT_IN = %w[
      rspec rspec-core rspec-expectations rspec-mocks rspec-support rspec-rails minitest minitest-mock
      webmock vcr faker factory_bot factory_bot_rails simplecov simplecov-html simplecov_json_formatter
      database_cleaner database_cleaner-core database_cleaner-active_record database_cleaner-mongo
      database_cleaner-mongoid database_cleaner-redis database_cleaner-sequel
    ].freeze
    # They start a process per core, each of which would start workers of its own.
    PARALLEL_RUNNERS = %w[parallel_tests turbo_tests].freeze

    BINSTUBS = { 'rspec' => 'rspec-core', 'minitest' => 'minitest' }.freeze
    # Where commands are written down.
    COMMAND_FILES = %w[
      .github/workflows/*.{yml,yaml} .gitlab-ci.yml .circleci/config.yml .buildkite/*.yml Rakefile
      lib/tasks/**/*.rake Makefile Justfile Procfile* bin/*
    ].freeze
    PARALLEL_COMMAND = /\b(?:parallel_(?:rspec|test)|turbo_tests|parallel:(?:spec|test|rake|setup|create|prepare))\b/

    SUITES = { 'rspec' => %w[spec _spec.rb], 'minitest' => %w[test _test.rb] }.freeze

    # The gems the Gemfile names, and the names each gem in the bundle depends on.
    Bundle = Struct.new(:named, :needs) do
      def self.current
        return new([], {}) unless defined?(::Bundler) && ::Bundler::SharedHelpers.in_bundle?

        new(::Bundler.definition.dependencies.map(&:name),
            ::Bundler.load.specs.to_h { |spec| [spec.name, spec.runtime_dependencies.map(&:name)] })
      end
    end

    def initialize(root: Dir.pwd, bundle: Bundle.current, out: $stdout)
      @root = root
      @bundle = bundle
      @out = out
    end

    def run
      todo = [replaced_gems, upstream_binstubs, *parallel_commands].compact
      @out.puts(environment, '', *suites, *unused_gems, '')
      @out.puts(todo.empty? ? 'Nothing left to do.' : ['To do:', *todo.map { |item| "  - #{item}" }])
      todo.empty? ? 0 : 1
    end

    private

    def environment
      config = FastRspec.configuration
      kind = config.pool == :fork ? 'forked processes' : 'threads'
      "fast_rspec #{VERSION} on #{RUBY_ENGINE} #{RUBY_ENGINE_VERSION}: #{config.workers} workers (#{kind}), " \
        "#{Render.native? ? 'C extension' : 'pure Ruby'}"
    end

    def suites
      found = SUITES.filter_map do |name, (dir, suffix)|
        count = files("#{dir}/**/*#{suffix}").size
        "  #{name.ljust(8)}  #{dir}/, #{count} #{count == 1 ? 'file' : 'files'}#{serial_note(name)}" if count.positive?
      end
      found.empty? ? ['  no *_spec.rb in spec/ and no *_test.rb in test/'] : found
    end

    # Rails leaves the choice to the suite, and so do we.
    def serial_note(name)
      return unless name == 'minitest' && File.exist?(path('bin/rails'))

      ', one at a time: test_helper.rb does not call `parallelize`' if files('test/**/*.rb').none? do |file|
        File.read(path(file)).match?(/^\s*parallelize\b/)
      end
    end

    # A gem that builds on RSpec brings it along. Ours is loaded all the same.
    def unused_gems
      brought = (@bundle.needs.keys & BUILT_IN) - @bundle.named
      return if brought.empty?

      "  in the bundle for other gems' sake, not used: #{brought.sort.join(', ')}"
    end

    def replaced_gems
      gems = @bundle.named & (BUILT_IN + PARALLEL_RUNNERS)
      return if gems.empty?

      "these gems are built in, take them out of the Gemfile or gemspec: bundle remove #{gems.sort.join(' ')}"
    end

    def upstream_binstubs
      stale = BINSTUBS.filter_map do |name, gem|
        file = path("bin/#{name}")
        "bin/#{name}" if File.file?(file) && File.read(file).match?(/["']#{gem}["']/)
      end
      return if stale.empty?

      "#{stale.join(' and ')} would start the upstream gem: bundle binstubs fast_rspec --force"
    end

    def parallel_commands
      files(COMMAND_FILES).select { |file| File.file?(path(file)) }.flat_map do |file|
        File.foreach(path(file), encoding: 'BINARY').with_index(1).filter_map do |line, number|
          command = line[PARALLEL_COMMAND]
          "#{file}:#{number} calls #{command}: rspec, minitest and rails test run on every core themselves" if command
        end
      end
    end

    def files(patterns) = Dir.glob(patterns, base: @root).sort
    def path(file) = File.join(@root, file)
  end
end
