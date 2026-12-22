# frozen_string_literal: true

module Minitest
  # Platform checks, usable in class bodies and in tests: `skip 'no fork' if windows?`
  module Guard
    def jruby?(platform = RUBY_PLATFORM) = platform == 'java'

    def mri?(platform = RUBY_DESCRIPTION) = platform.start_with?('ruby')

    def osx?(platform = RUBY_PLATFORM) = platform.include?('darwin')

    def windows?(platform = RUBY_PLATFORM) = platform.match?(/mswin|mingw/)

    if Minitest.legacy_api?
      { maglev?: 'maglev', rubinius?: 'rbx' }.each do |name, engine|
        define_method(name) do |platform = RUBY_ENGINE|
          where = Minitest.filter_backtrace(caller).first.split(':in ', 2).first
          warn "DEPRECATED: `#{name}` called from #{where}. This will fail in Minitest 6."
          platform == engine
        end
      end
    end
  end
end
