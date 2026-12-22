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

module Minitest
  # The methods of tmpdir. It defines them on Dir itself, where they come before these.
  module LazyTmpdir
    %i[mktmpdir tmpdir].each do |name|
      define_method(name) do |*args, **options, &block|
        require 'tmpdir'
        public_send(name, *args, **options, &block)
      end
    end
  end
  private_constant :LazyTmpdir
  Dir.extend(LazyTmpdir)
  Dir.autoload(:Tmpname, 'tmpdir')
end
