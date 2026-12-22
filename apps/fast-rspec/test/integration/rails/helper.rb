# frozen_string_literal: true

require 'fileutils'
require 'open3'
require 'tmpdir'

# Runs commands in a throwaway copy of the sample app, the way a user would.
module RailsAppHelper
  ROOT = File.expand_path('../../..', __dir__)
  Outcome = Struct.new(:output, :status) do
    def success? = status.success?
  end

  # `files` maps paths to contents. A test's assertions run in the block, with the app there.
  def in_app(files = {})
    Dir.mktmpdir('fast_rspec_rails') do |dir|
      FileUtils.cp_r("#{__dir__}/app/.", dir)
      @app = dir
      files.each { |path, content| write(path, content) }
      yield
    end
  end

  def write(path, content)
    target = File.join(@app, path)
    FileUtils.mkdir_p(File.dirname(target))
    File.write(target, content)
  end

  def read(path) = File.read(File.join(@app, path))

  # As if not from a test: the worker that this one runs in has a number, and tells what its tests
  # start to use one worker.
  def run_command(*command, env: {})
    env = { 'RAILS_ENV' => 'test', 'RUBYOPT' => "-r#{__dir__}/shim.rb", 'PARALLEL_WORKERS' => nil,
            'FAST_RSPEC_WORKERS' => nil, 'TEST_ENV_NUMBER' => nil }.merge(env)
    Outcome.new(*Open3.capture2e(env, *command, chdir: @app))
  end

  def rails(*, **) = run_command('bin/rails', *, **)
  def rspec(*, **) = run_command('ruby', "#{ROOT}/exe/rspec", *, **)

  def assert_passes(outcome) = assert_predicate(outcome, :success?, outcome.output)
  def assert_output(outcome, text) = assert(outcome.output[text], "no #{text.inspect} in:\n#{outcome.output}")
  def refute_output(outcome, text) = assert_nil(outcome.output[text])

  def rails_version = Gem::Version.new(Gem.loaded_specs.fetch('railties').version)
end
