# frozen_string_literal: true

# The RSpec and the Minitest suite of a demo app, unchanged, on the upstream gems, on fast_rspec with four workers
# and on fast_rspec in one process. Each has to pass, with the same number of tests: that is what drop-in means.
#
#   demo/ruby/bin/stacks                       everything; demo/rails/bin/stacks for the Rails app
#   demo/rails/bin/stacks fast_rspec rspec     only these runs (or upstream, serial) and suites (or minitest)
#   DEMO_JS=0 demo/rails/bin/stacks            without the browser tests, which need Chrome
#
# The output of each run is in tmp/stacks/ of the app.
require 'fileutils'
require 'open3'

APP = ARGV.shift
ROOT = File.join(__dir__, APP)
LOGS = File.join(ROOT, 'tmp/stacks')
SUITES = { 'rspec' => %w[bundle exec rspec],
           'minitest' => APP == 'rails' ? %w[bin/rails test:all] : %w[bundle exec rake test] }.freeze
RUNS = { 'upstream' => ['upstream', nil], 'fast_rspec' => %w[fast_rspec 4], 'serial' => %w[fast_rspec 1] }.freeze
PREPARATIONS = [%w[bundle install --quiet], *([%w[bin/rails db:prepare]] if APP == 'rails')].freeze
# Not among the machine's gems, where the commands of our checkout would shadow upstream's.
BUNDLE = ENV.fetch('BUNDLE_PATH', File.expand_path('../tmp/bundle/lib', __dir__)).freeze

# As RSpec, Minitest and `rails test` list them.
FAILED_TESTS = /^(rspec .+ # .*)$|^ *(?:\d+\) )?(?:Failure|Error):\n(.+?)(?: \[[^\]]*:\d+\])?:$/

Result = Struct.new(:suite, :run, :passed, :counts, :seconds, :log) do
  # The failed tests, or else the error that kept the suite from running.
  def failures
    output = File.read(log)
    tests = output.scan(FAILED_TESTS).flat_map(&:compact)
    return tests if tests.any?

    [output.lines.grep(/Error|Could not|cannot load/).first || output.lines.last].compact.map(&:strip)
  end
end

NAMES = [*RUNS.keys, *SUITES.keys].freeze
abort "usage: demo/#{APP}/bin/stacks [#{NAMES.join('|')}]…" if (ARGV - NAMES).any?

def chosen(names) = (ARGV & names).then { |given| given.empty? ? names : given }

# The caller may be in a bundle itself.
def environment(stack, workers)
  inherited = ENV.keys.grep(/\A(?:BUNDLE_|BUNDLER_|GEM_|RUBYGEMS_|RUBYOPT)/).to_h { |name| [name, nil] }
  inherited.merge('STACK' => stack, 'BUNDLE_GEMFILE' => "#{ROOT}/gemfiles/#{stack}.gemfile", 'BUNDLE_PATH' => BUNDLE,
                  'RAILS_ENV' => 'test', 'FAST_RSPEC_WORKERS' => workers)
end

def execute(env, command, log)
  output, status = Open3.capture2e(env, *command, chdir: ROOT)
  File.write(log, "$ #{command.join(' ')}\n#{output}")
  [output, status.success?]
end

def counts(output)
  ran, failed, errors, skipped =
    output.scan(/^(\d+) runs, \d+ assertions, (\d+) failures, (\d+) errors, (\d+) skips/).last ||
    output.scan(/^(\d+) examples?, (\d+) failures?()(?:, (\d+) pending)?/).last
  ran ? "#{ran} tests, #{failed.to_i + errors.to_i} failed, #{skipped.to_i} skipped" : 'none'
end

FileUtils.mkdir_p(LOGS)
prepared = {}
results = chosen(RUNS.keys).flat_map do |run|
  stack, workers = RUNS.fetch(run)
  env = environment(stack, workers)
  setup = "#{LOGS}/setup-#{stack}.log"
  prepared[stack] = PREPARATIONS.all? { |command| execute(env, command, setup).last } unless prepared.key?(stack)
  next [Result.new('setup', run, false, 'none', 0, setup)] unless prepared[stack]

  chosen(SUITES.keys).map do |suite|
    log = "#{LOGS}/#{suite}-#{run}.log"
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    output, passed = execute(env, SUITES.fetch(suite), log)
    seconds = Process.clock_gettime(Process::CLOCK_MONOTONIC) - started
    Result.new(suite, run, passed, counts(output), seconds, log).tap do |result|
      puts "#{passed ? '✓' : '✗'} #{suite.ljust(8)} #{run.ljust(10)} #{result.counts.ljust(34)} #{seconds.round(1)} s"
    end
  end
end

# In CI, bin/summarize looks for `Failed in` and what is indented below it.
def report(title, lines) = puts("\nFailed in #{title}:", lines.map { |line| "  #{line}" })

failed = results.reject(&:passed)
failed.each do |result|
  report("#{result.suite} on #{result.run}, #{result.log.delete_prefix("#{File.dirname(__dir__)}/")}", result.failures)
end
different = results.select(&:passed).group_by(&:suite).select { |_suite, runs| runs.uniq(&:counts).size > 1 }
different.each do |suite, runs|
  report("#{suite}, not the same tests", runs.map { |result| "#{result.run}: #{result.counts}" })
end
exit(failed.empty? && different.empty?)
