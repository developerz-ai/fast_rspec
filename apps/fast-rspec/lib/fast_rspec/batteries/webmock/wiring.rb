# frozen_string_literal: true

module FastRspec
  module Batteries
    module WebMock
      # What may go out is the suite's to decide, by `require 'webmock/rspec'` or in code, as
      # upstream. This only keeps the stubs of tests that run at the same time apart.
      module Wiring
        KEY = :webmock
        private_constant :KEY

        module_function

        # A test may be the first to mention it.
        def applies? = true
        def configured_by_user? = false

        # Forked workers have a copy of everything; threads share it unless told otherwise.
        def install!
          Runner::Hooks.on(:worker_boot, KEY) do
            ::WebMock::Scope.isolate! if loaded? && Thread.current != Thread.main
          end
          Runner::Hooks.on(:worker_exit, KEY) do
            ::WebMock::Scope.release! if loaded? && Thread.current != Thread.main
          end
        end

        def loaded? = Object.const_defined?(:WebMock) && !Object.autoload?(:WebMock)
        private_class_method :loaded?
      end
    end
  end
end
