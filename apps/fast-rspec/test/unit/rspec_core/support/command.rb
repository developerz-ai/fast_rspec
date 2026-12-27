# frozen_string_literal: true

require 'fileutils'
require 'tmpdir'
require_relative '../../support/ruby_command'

module RSpecCore
  # Runs our `rspec` command on spec files in a directory of their own.
  module Command
    # Each test runs `rspec` in a process of its own, so they can run side by side: on threads
    # too, where a JVM's start-up would otherwise be paid one test after another.
    def self.included(test_class) = test_class.parallelize_me!

    ROOT = File.expand_path('../../../..', __dir__)
    EXECUTABLE = File.join(ROOT, 'exe/rspec')
    # A tty, CI or user setting must not decide what the tests see.
    ENVIRONMENT = { 'SPEC_OPTS' => nil, 'RUBYOPT' => nil, 'CI' => nil, 'HOME' => '/nonexistent',
                    'SHELL' => '/bin/bash', 'XDG_CONFIG_HOME' => nil,
                    'FAST_RSPEC_WORKERS' => '1', 'FAST_RSPEC_POOL' => nil }.freeze

    Result = Struct.new(:out, :err, :status) do
      # Without what differs from run to run.
      def normalized
        out.gsub(/[\d.]+([eE]-\d+)? (seconds?|minutes?)/, 'T')
           .gsub(/"(run_time|duration|load_time)":[\d.eE-]+/, '"\1":T')
           .gsub(/[\d.]+s</, 'Ts<').gsub(/duration = "[^"]*"/, 'T')
           .gsub(/^\d+ more groups? or class(es)? failed .*\n/, '') # on a busy machine there is no time for all
      end
    end

    def with_specs(files)
      Dir.mktmpdir('rspec_core') do |dir|
        files.each do |name, content|
          path = File.join(dir, name)
          FileUtils.mkdir_p(File.dirname(path))
          File.write(path, content)
        end
        yield dir
      end
    end

    # What passes only when it runs again, alone, does so for a reason, which a test has to expect.
    def rspec(dir, *, env: {}, clashes: false, **)
      out, err, status = RubyCommand.capture(ENVIRONMENT.merge(env), EXECUTABLE, *, chdir: dir, **)
      raise Minitest::Assertion, out + err if !clashes && (out + err).include?('passed alone')

      Result.new(out, err, status.exitstatus)
    end

    def run_spec(content, *args, **)
      with_specs('a_spec.rb' => content) { |dir| rspec(dir, 'a_spec.rb', *args, **) }
    end
  end
end
