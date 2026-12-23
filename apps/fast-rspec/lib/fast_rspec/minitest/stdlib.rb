# frozen_string_literal: true

# Suites lean on the stdlib that upstream happens to load. Here it loads when it is first used:
# tmpdir and optparse alone take longer than all of our Minitest.
autoload :Delegator,       'delegate'
autoload :Etc,             'etc'
autoload :FileUtils,       'fileutils'
autoload :OptionParser,    'optparse'
autoload :SimpleDelegator, 'delegate'
autoload :StringIO,        'stringio'
autoload :Tempfile,        'tempfile'
require 'fast_rspec/stdlib/tmpdir'
