# frozen_string_literal: true

require_relative 'find_minimal_combination'
require_relative 'path_expander'
require_relative 'server'
require 'shellwords'

module Minitest
  # Finds the tests that make another one fail. Runs the suite in subprocesses, with fewer and
  # fewer tests, and listens to their results through Minitest::Server.
  class Bisect
    VERSION = '1.8.0'

    # Like the command's own, but keeps ruby's flags for the subprocesses.
    class PathExpander < VendoredPathExpander
      TEST_GLOB = Minitest::PathExpander::TEST_GLOB

      attr_accessor :rb_flags

      def initialize(args = ARGV)
        super(args, TEST_GLOB, 'test')
        self.rb_flags = []
      end

      def process_flags(flags)
        ruby, rest = flags.partition { |flag| flag.match?(/\A-[Idw]/) }
        rb_flags.concat(ruby)
        rest
      end
    end

    SHH = case ENV['MTB_VERBOSE'].to_i
          when 0 then ' > /dev/null 2>&1'
          when 1 then ' > /dev/null'
          end

    # One process, one order: the order is what is being examined.
    ENVIRONMENT = { 'MINITEST_SERVER' => '1', 'FAST_RSPEC_WORKERS' => '1' }.freeze

    # failures: { file => { class => [method] } }; culprits: the tests that ran before the
    # first failure.
    attr_accessor :tainted, :failures, :culprits, :seen_bad
    alias tainted? tainted

    def self.run(args)
      new.run(args)
    rescue StandardError => e
      warn e.message, 'Try running with MTB_VERBOSE=2 to verify.'
      exit 1
    end

    def initialize
      self.culprits = []
      self.failures = Hash.new { |files, file| files[file] = Hash.new { |classes, name| classes[name] = [] } }
    end

    def reset
      self.seen_bad = false
      self.tainted = false
      failures.clear
    end

    def run(args)
      Server.run(self)
      flags = args.dup
      expander = PathExpander.new(flags)
      files = expander.process.to_a
      command = bisect_methods(files, expander.rb_flags, [*flags, '--server', Process.pid.to_s])

      puts 'Final reproduction:', ''
      system(ENVIRONMENT, without_server(command))
    ensure
      Server.stop
    end

    # With a -n among the flags the hunt is for tests that make those pass; else for tests that
    # make others fail. Returns the smallest command that shows it.
    def bisect_methods(files, rb_flags, mt_flags)
      names, mt_flags = mt_flags.partition { |flag| flag.match?(/\A(?:-n|--name)/) }
      bad = failing_alone(build_files_cmd(files, rb_flags, mt_flags + names)) if names.any?
      command = build_files_cmd(files, rb_flags, mt_flags)
      bad = bad ? reproduce_false_positive(command, bad) : reproduce(command)

      # Only what ran before the first bad test can have caused it.
      position = culprits.index(bad.first)
      self.culprits = culprits.take(position + 1) if position
      report_minimal(command, minimize(command, bad, fails: names.empty?), bad)
    end

    def time_it(prompt, command)
      print prompt
      started = Time.now
      system(ENVIRONMENT, "#{command} #{SHH}")
      Server.sync
      puts format(' in %.2f sec', Time.now - started)
    end

    def map_failures
      failures.values.flat_map(&:to_a).flat_map { |name, tests| tests.map { |test| "#{name}##{test}" } }.sort
    end

    def build_files_cmd(files, rb_flags, mt_flags, cmd: $PROGRAM_NAME)
      [cmd, *rb_flags, *files, *mt_flags].shelljoin
    end

    def build_methods_cmd(command, culprits = [], bad = nil)
      reset
      command += " -n #{build_re(culprits + bad).shellescape}" if bad
      puts '', command, '' if ENV['MTB_VERBOSE'].to_i.positive?
      command
    end

    def build_re(tests)
      groups = tests.map { |test| test.split('#', 2) }.group_by(&:first).map do |klass, pairs|
        "#{Regexp.escape(klass)}#(?:#{pairs.map { |_klass, name| Regexp.escape(name) }.uniq.join('|')})"
      end
      "/^(?:#{groups.join('|')})$/"
    end

    # Called by the server.
    def minitest_start = failures.clear

    def minitest_result(file, klass, method, fails, _assertions, _time)
      if fails.all?(Skip)
        culprits << "#{klass}##{method}" unless seen_bad
      else
        self.seen_bad = self.tainted = true
        failures[file][klass] << method
      end
    end

    private

    def failing_alone(command)
      time_it('reproducing w/ scoped failure (inverted run!)...', build_methods_cmd(command))
      raise 'No failures. Probably not a false positive. Aborting.' if failures.empty?

      map_failures
    end

    def reproduce_false_positive(command, bad)
      time_it('reproducing false positive...', build_methods_cmd(command))
      raise 'Reproduction failed? Not false positive. Aborting.' if tainted?
      raise 'Verification failed. No culprits? Aborting.' if culprits.empty? || seen_bad

      bad
    end

    def reproduce(command)
      time_it('reproducing...', build_methods_cmd(command))
      raise 'Reproduction run passed? Aborting.' unless tainted?
      raise 'Verification failed. No culprits? Aborting.' if culprits.empty? && seen_bad

      map_failures.tap do |bad|
        time_it('verifying...', build_methods_cmd(command, [], bad))
        warn 'Tests fail by themselves. This may not be an ordering issue.' if map_failures == bad
      end
    end

    def minimize(command, bad, fails:)
      found, count = culprits.find_minimal_combination_and_count do |sample|
        time_it("# of culprit methods: #{sample.size}", build_methods_cmd(command, sample, bad))
        tainted? == fails
      end
      puts '', "Minimal methods found in #{count} steps:", ''
      found
    end

    def report_minimal(command, found, bad)
      command = build_methods_cmd(command, found, bad)
      puts "Culprit methods: #{(found + bad).inspect}", '', without_server(command), ''
      command
    end

    def without_server(command) = command.sub(/--server \d+/, '')
  end
end
