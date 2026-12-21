# frozen_string_literal: true

# What `require 'minitest'` loads: the runtime, Minitest::Test and its assertions. The spec
# DSL, mocks, benchmarks and plugins have their own require paths, as upstream.

# Suites lean on the stdlib that upstream happens to load; autoload keeps that working for free.
autoload :Etc,          'etc'
autoload :OptionParser, 'optparse'
autoload :StringIO,     'stringio'
autoload :Tempfile,     'tempfile'

require_relative 'base'
require_relative 'minitest/version'
require_relative 'minitest/compress'
require_relative 'minitest/failures'
require_relative 'minitest/backtrace_filter'
require_relative 'minitest/guard'
require_relative 'minitest/runnable'
require_relative 'minitest/result'
require_relative 'minitest/reporters'
require_relative 'minitest/parallel'
require_relative 'minitest/plugins'
require_relative 'minitest/runtime'
require_relative 'minitest/test'

# Set by a bisecting parent process, which listens to this run.
if ENV['MINITEST_SERVER']
  require_relative 'minitest/server_plugin'
  Minitest.register_plugin(:server)
end
