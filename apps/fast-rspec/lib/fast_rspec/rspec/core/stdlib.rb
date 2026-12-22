# frozen_string_literal: true

# Suites lean on the stdlib that rspec-core loads for itself. Here it loads when it is first used.
require 'fast_rspec/stdlib/autoloads'
autoload :OptionParser,  'optparse'
autoload :OptParse,      'optparse'
autoload :Shellwords,    'shellwords'
autoload :StringIO,      'stringio'
autoload :StringScanner, 'strscan'

module RSpec
  module Core
    # The methods of shellwords. It defines them on String and Array themselves, where they come
    # before these.
    module LazyShellwords
      { String => %i[shellescape shellsplit], Array => %i[shelljoin] }.each do |type, names|
        type.include(Module.new do
          names.each do |name|
            define_method(name) do
              require 'shellwords'
              public_send(name)
            end
          end
        end)
      end
    end
    private_constant :LazyShellwords
  end
end
