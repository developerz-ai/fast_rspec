# frozen_string_literal: true

# Suites lean on the stdlib that rspec-core loads for itself. Here it loads when it is first used.
require 'fast_rspec/stdlib/autoloads'
require 'fast_rspec/stdlib/late_methods'
autoload :OptionParser,  'optparse'
autoload :OptParse,      'optparse'
autoload :Shellwords,    'shellwords'
autoload :StringIO,      'stringio'
autoload :StringScanner, 'strscan'

FastRspec::LateMethods.add(String, 'shellwords', :shellescape, :shellsplit)
FastRspec::LateMethods.add(Array, 'shellwords', :shelljoin)
