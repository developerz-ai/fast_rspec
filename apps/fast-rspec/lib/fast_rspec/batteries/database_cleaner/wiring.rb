# frozen_string_literal: true

module FastRspec
  module Batteries
    module DatabaseCleaner
      # Cleaning is for the suite to ask for: whoever turned Rails' transactions off and calls
      # nothing may rely on what earlier tests, or a `before(:suite)`, left in the database.
      module Wiring
        class << self
          # Whether it is used shows only once a test calls it.
          def applies? = true
          def configured_by_user? = false

          # Cleaners hold the state of a running test, so workers in one process need their own.
          def install!
            home = Process.pid
            Runner::Hooks.on(:worker_boot, :database_cleaner) do |id|
              ::DatabaseCleaner.isolate_worker(id) if Process.pid == home && defined?(::DatabaseCleaner::Cleaners)
            end
          end
        end
      end
    end
  end
end
