# frozen_string_literal: true

# Time.parse, #to_json and these constants are there for any suite that loads upstream's.
require 'json'
require 'time'
autoload :Delegator,       'delegate'
autoload :Digest,          'digest'
autoload :Etc,             'etc'
autoload :Forwardable,     'forwardable'
autoload :Open3,           'open3'
autoload :Psych,           'psych'
autoload :Ripper,          'ripper'
autoload :SecureRandom,    'securerandom'
autoload :SimpleDelegator, 'delegate'
autoload :StringScanner,   'strscan'
autoload :Tempfile,        'tempfile'
autoload :YAML,            'yaml'

require 'fast_rspec/upstream'
require 'fast_rspec/stdlib/autoloads'
require 'fast_rspec/stdlib/tmpdir'
FastRspec::LateMethods.add(Object, 'yaml', :to_yaml)

require 'fast_rspec/batteries/simplecov/namespace'

# Code coverage under upstream's API: configuration, lifecycle and reports of simplecov 0.22 and
# 1.x, plus one merged result for every worker of our parallel runner.
module SimpleCov
  extend Configuration
  extend Lifecycle
  extend ParallelCoordination
  extend Reporting
end

require 'fast_rspec/batteries/simplecov/defaults' unless ENV['SIMPLECOV_NO_DEFAULTS']
