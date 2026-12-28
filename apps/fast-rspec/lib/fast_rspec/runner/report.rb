# frozen_string_literal: true

module FastRspec
  module Runner
    # `fast_rspec report`: what earlier runs have left behind about the suite, in the order of what is worth acting
    # on. Runs no test and loads nothing of the project.
    class Report
      autoload :Forecast, 'fast_rspec/runner/report/forecast'
      autoload :Github,   'fast_rspec/runner/report/github'
      autoload :Phrases,  'fast_rspec/runner/report/phrases'
      autoload :Suite,    'fast_rspec/runner/report/suite'
      autoload :Text,     'fast_rspec/runner/report/text'

      # Of what `--json` prints. Goes up if a key changes its meaning or goes, not for a new one.
      VERSION = 1

      OUTPUTS = [nil, '--json', '--github'].freeze
      USAGE = 'usage: fast_rspec report [-n WORKERS] [--json | --github]'
      NOTHING_YET = 'nothing is known of an earlier run here. Run the suite once, with more than one worker'
      FORGETFUL = 'the last run had no log of an earlier one to go by. If CI keeps tmp/fast_rspec from run to run, ' \
                  'files that take long go first, and what clashed stays apart: ' \
                  "#{Timings::GUIDE}#keep-what-a-run-has-learned".freeze
      private_constant :OUTPUTS, :USAGE, :NOTHING_YET, :FORGETFUL

      # Without need of quotes in a shell.
      PLAIN = %r{\A[\w@%+=:,./-]+\z}

      # What runs these tests again, as a line for a shell.
      def self.command(arguments)
        words = arguments.map { |word| word.match?(PLAIN) ? word : "'#{word.gsub("'", "'\\\\''")}'" }
        [*(%w[bundle exec] if ENV.key?('BUNDLE_GEMFILE')), 'fast_rspec', *words].join(' ')
      end

      def initialize(root: Dir.pwd, out: $stdout, env: ENV)
        @root = root
        @out = out
        @env = env
      end

      # Returns the exit code.
      def run(arguments)
        output = arguments.first
        return failed(USAGE, Environment::USAGE) if arguments.size > 1 || !OUTPUTS.include?(output)

        @part = Partition.take
        @log = @part&.log(@root) || RuntimeLog.local(@root)
        found = suites
        # A step after the tests is not to fail over a run that had a single worker.
        return failed(NOTHING_YET, output == '--github' ? 0 : 1) if found.empty?

        Runner.say(FORGETFUL) if forgetful?
        write(output, found)
      end

      private

      def failed(problem, status = 1)
        Runner.say(problem)
        status
      end

      # What there is to say about each, RSpec's first.
      def suites
        entries = @log.to_h.select { |group, _| here?(group) }.group_by { |group, _| framework(group) }
        config = config()
        %w[rspec minitest].filter_map do |name|
          failed = FailedTests.load(name, RuntimeLog.local(@root))
          next unless failed || entries.key?(name)

          Suite.new(name, entries.fetch(name, []).to_h, @log.own(Ledger::SETUP), config, failed).to_h
        end
      end

      def here?(group) = group.file != Ledger::SETUP.file && File.exist?(File.absolute_path(group.file, @root))

      # RSpec's groups are called after their place in the file.
      def framework(group) = Partition::Names.place?(group.name) ? 'rspec' : 'minitest'

      # As many workers as the last run could have had, which the project or Rails' `parallelize` may have limited,
      # unless this command is told of a number.
      def config
        Configuration.new.tap do |config|
          workers = @log.own(Ledger::SETUP)&.tests.to_i
          config.limit_workers(workers) if workers > 1
        end
      end

      # Whether the last run had to do without a log.
      def first_run? = @log.own(Ledger::SETUP)&.first_run ? true : false

      # A job on CI that could do better. One of several goes by the timings in the repository.
      def forgetful? = first_run? && @part.nil? && !['', 'false'].include?(@env.fetch('CI', ''))

      def write(output, suites)
        case output
        when '--github'
          return Github.new(suites, root: @root, out: @out, env: @env).write(*(FORGETFUL if forgetful?))
        when '--json' then @out.puts json(suites)
        else @out.puts Text.new(suites).lines
        end
        0
      end

      def json(suites)
        require 'json'
        JSON.pretty_generate(version: VERSION, first_run: first_run?, suites: suites)
      end
    end
  end
end
