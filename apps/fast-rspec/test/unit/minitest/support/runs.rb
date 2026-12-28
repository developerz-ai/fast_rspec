# frozen_string_literal: true

require 'tmpdir'
require_relative '../../support/ruby_command'

# Runs a Minitest suite in a process of its own, on our implementation.
module MinitestRuns
  LIB = File.expand_path('../../../../lib', __dir__)
  LOAD_PATH_FLAGS = ["-I#{LIB}/compat", "-I#{LIB}", "-I#{__dir__}"].freeze
  LEGACY = "Gem.loaded_specs['minitest'] = Gem::Specification.new('minitest', '5.27.0')"

  # Child processes start outside of our own bundle: it lacks the drb gem that minitest/server
  # needs. RubyGems itself reads BUNDLER_SETUP, so RUBYOPT is not all there is to clear.
  UNBUNDLED = ENV.keys.grep(/\A(?:BUNDLE|RUBYOPT|RUBYLIB)/).to_h { |name| [name, nil] }.freeze

  Run = Struct.new(:out, :err, :status) do
    def success? = status.success?

    def totals = out[/\d+ runs, \d+ assertions, \d+ failures, \d+ errors, \d+ skips/]
  end

  # For the bootstrap harness.
  module Assertions
    def assert_passed(run) = assert_predicate(run, :success?, run.err + run.out)

    def assert_failed(run) = refute_predicate(run, :success?)

    def refute_includes(collection, item)
      refute_predicate(collection.scan(item), :any?)
    end
  end

  module_function

  # Workers: 0 for a serial run. Runs in an empty directory, so no runtime log interferes. What
  # passes only when it runs again, alone, does so for a reason, which a test has to expect.
  def suite(code, *args, workers: 0, pool: 'fork', legacy: false, env: {}, clashes: false, **) # rubocop:disable Metrics/ParameterLists
    env = { 'FAST_RSPEC_WORKERS' => [workers, 1].max.to_s, 'FAST_RSPEC_POOL' => pool, 'MT_NO_SKIP_MSG' => '1',
            'SEED' => nil, 'N' => nil, 'MT_CPU' => nil, **UNBUNDLED }.merge(env)
    script = "#{"#{LEGACY}; " if legacy}require 'minitest/autorun'\n#{code}"
    Dir.mktmpdir do |dir|
      file = File.join(dir, 'suite.rb')
      File.write(file, script)
      run = Run.new(*RubyCommand.capture(env, *LOAD_PATH_FLAGS, file, *args, chdir: dir, **))
      raise Minitest::Assertion, run.out if !clashes && run.out.include?('passed alone')

      run
    end
  end
end
