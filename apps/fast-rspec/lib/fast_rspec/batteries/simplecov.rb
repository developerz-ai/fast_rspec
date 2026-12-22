# frozen_string_literal: true

# Time.parse, #to_json and these constants are there for any suite that loads upstream's.
require 'json'
require 'time'
autoload :CGI,           'cgi/escape'
autoload :Digest,        'digest'
autoload :Etc,           'etc'
autoload :Forwardable,   'forwardable'
autoload :StringScanner, 'strscan'

require 'fast_rspec/upstream'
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
