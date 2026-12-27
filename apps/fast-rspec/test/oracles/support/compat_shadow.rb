# frozen_string_literal: true

# RUBYOPT requires run before any suite code. `bundle exec` prepends its own
# `-rbundler/setup` to RUBYOPT (Bundler::SharedHelpers#set_rubyopt unshifts
# it), so the suite process has the bundle activated before this file loads -
# but the `bundle` process itself inherits our RUBYOPT unchanged and loads
# this shim first. Activating the bundle here covers both processes: the gem
# paths are on $LOAD_PATH before the unshift below, so lib/compat stays ahead
# of upstream and `require 'fast_rspec'` resolves against the activated
# bundle.
require 'bundler/setup'

compat_dir = File.expand_path('../../../lib/compat', __dir__)
# Moved, not just added: a subprocess started with -I has it on the path already, behind upstream.
$LOAD_PATH.delete(compat_dir)
$LOAD_PATH.unshift(compat_dir)
require 'fast_rspec'

# A suite can put the checkout's own lib/ ahead of ours (rspec does so with ./lib) and then pass
# by testing upstream itself. Every process of the suite reports the upstream library files it
# loaded; the runner refuses a result that has any. Helpers upstream ships for specs are not
# the library under test, and rake only launches the processes that run tests.
if ENV['ORACLE_LEAKS'] && ENV['ORACLE_SRC']
  at_exit do
    next if File.basename($PROGRAM_NAME) == 'rake' # `bundle` until bundler hands over, so asked last

    library = %r{\A#{Regexp.escape(File.realpath(ENV.fetch('ORACLE_SRC')))}/(?:[^/]+/)?lib/(?!rspec/support/spec|hoe/)}
    leaks = $LOADED_FEATURES.grep(library)
    File.write(ENV.fetch('ORACLE_LEAKS'), leaks.map { |path| "#{path}\n" }.join, mode: 'a') if leaks.any?
  end
end

if ENV['ORACLE_SRC'] && %w[rspec-expectations rspec-mocks].include?(ENV.fetch('ORACLE_NAME', nil))
  require_relative 'rspec_warning_setup'
end
