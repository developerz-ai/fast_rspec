# frozen_string_literal: true

require 'test_helper'
require 'open3'

class RSpecCoreRakeTaskTest < Minitest::Test
  LIB = File.expand_path('../../../lib', __dir__)

  # There a backslash is one more directory, and Ruby takes off single quotes itself.
  def test_patterns_reach_rspec_on_windows
    assert_includes command_on('mingw32'),
                    "--pattern 'spec/gem/**/*_spec.rb' --exclude-pattern 'spec/gem/rails/**/*_spec.rb'"
  end

  def test_patterns_reach_rspec_elsewhere
    assert_includes command_on('linux-gnu'),
                    '--pattern spec/gem/\*\*/\*_spec.rb --exclude-pattern spec/gem/rails/\*\*/\*_spec.rb'
  end

  # What the task gives the shell of a system.
  def command_on(system)
    out, status = Open3.capture2e({ 'RUBYOPT' => nil, 'SPEC' => nil }, RbConfig.ruby, "-I#{LIB}/compat", "-I#{LIB}",
                                  '-e', <<~RUBY, system)
                                    RbConfig::CONFIG['host_os'] = ARGV.first
                                    require 'rspec/core/rake_task'
                                    task = RSpec::Core::RakeTask.new do |spec|
                                      spec.pattern = 'spec/gem/**/*_spec.rb'
                                      spec.exclude_pattern = 'spec/gem/rails/**/*_spec.rb'
                                      spec.verbose = false
                                    end
                                    def task.system(command) = puts(command) || true
                                    Rake::Task[:spec].invoke
                                  RUBY
    assert_predicate status, :success?, out
    out
  end
end
