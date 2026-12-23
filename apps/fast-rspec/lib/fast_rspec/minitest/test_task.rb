# frozen_string_literal: true

require 'shellwords'
require 'rbconfig'
begin
  require 'rake/tasklib'
rescue LoadError => e
  warn e.message
  return
end
require_relative 'version' unless defined?(Minitest::VERSION)

module Minitest
  # Rake tasks to run a suite:
  #
  #   Minitest::TestTask.create(:test) { |t| t.test_globs = ['test/**/*_test.rb'] }
  #
  # defines test, test:cmd, test:isolated and test:slow.
  class TestTask < Rake::TaskLib
    WINDOWS = RbConfig::CONFIG['host_os'].match?(/mswin|mingw/)

    # Environment variables holding whole command lines, and ones holding a name pattern.
    ARGUMENT_VARIABLES = %w[TESTOPTS FILTER A].freeze
    PATTERN_VARIABLES = if Minitest.legacy_api?
                          { 'N' => '-n', 'X' => '-e' }
                        else
                          { 'N' => '-i', 'I' => '-i', 'X' => '-x', 'E' => '-x' }
                        end.freeze

    attr_accessor :extra_args, :framework, :libs, :name, :test_globs, :warning, :test_prelude, :verbose

    def self.create(name = :test, &block)
      task = new(name)
      task.instance_eval(&block) if block
      task.process_env
      task.define
      task
    end

    def initialize(name = :test) # rubocop:disable Lint/MissingSuper -- TaskLib has none
      self.name = name
      self.extra_args = []
      self.framework = 'require "minitest/autorun"'
      self.libs = %w[lib test .]
      self.test_globs = ['test/**/test_*.rb', 'test/**/*_test.rb']
      self.verbose = Rake.application.options.trace || Rake.verbose == true
      self.warning = true
    end

    def process_env
      warn_about_env
      libs.unshift(*ENV['MT_LIB_EXTRAS'].to_s.split(File::PATH_SEPARATOR))
      PATTERN_VARIABLES.each { |variable, flag| extra_args.push(flag, ENV[variable]) if ENV[variable] }
      ARGUMENT_VARIABLES.each { |variable| extra_args.concat(Shellwords.split(ENV[variable])) if ENV[variable] }
      ENV.delete('N') if Minitest.legacy_api? # the suite would take it for a thread count
    end

    def define
      desc 'Run the test suite. Use N, X, A, and TESTOPTS to add flags/args.'
      task(name) { ruby make_test_cmd, verbose: verbose }

      desc 'Print out the test command. Good for profiling and other tools.'
      task("#{name}:cmd") { puts "ruby #{make_test_cmd}" }

      define_focused unless Minitest.legacy_api?
      define_isolated

      desc 'Run the test suite and report the slowest 25 tests.'
      task("#{name}:slow") do
        sh ["rake #{name} A=-v", "egrep '#test_.* s = .'", 'sort -n -k2 -t=', 'tail -25'].join(' | ')
      end
    end

    # The arguments for ruby that run the given files, or all of them.
    def make_test_cmd(globs = test_globs, path: nil, include: nil)
      files = Dir[*(path || globs)].sort.shuffle
      script = [test_prelude, framework, *files.map { |file| %(require "#{file}") }].compact.join('; ')
      arguments = include ? [*extra_args, '-i', include] : extra_args

      [("-I#{libs.join(File::PATH_SEPARATOR)}" unless libs.empty?),
       ('-w' if warning),
       '-e', "'#{script}'", '--', arguments.shelljoin].compact.join(' ')
    end

    private

    def warn_about_env
      %w[TESTOPTS FILTER].each do |variable|
        warn "#{variable} is deprecated in Minitest::TestTask. Use A instead" if ENV[variable]
      end
      return unless Minitest.legacy_api? && ENV['N'].to_i.positive?

      warn 'N is deprecated in Minitest::TestTask. Use MT_CPU instead'
    end

    def define_focused
      desc "Run the test suite, filtering for 'FU' in name (focused units?)."
      task("#{name}:fu") { ruby make_test_cmd(include: '/FU/'), verbose: verbose }
    end

    def define_isolated
      desc 'Show which test files fail when run in isolation.'
      task("#{name}:isolated") do
        require_relative 'isolated_runs'

        runs = IsolatedRuns.new(Dir[*test_globs].uniq.sort, threads: (ENV.delete('K') || 3).to_i,
                                                            times_file: ENV.delete('F'))
        exit 1 unless runs.call { |file| `#{Gem.ruby} #{make_test_cmd(path: file)} 2>&1` }
      end
      task "#{name}:deps" => "#{name}:isolated"
    end
  end
end
