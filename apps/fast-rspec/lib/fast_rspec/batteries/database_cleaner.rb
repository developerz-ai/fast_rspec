# frozen_string_literal: true

module FastRspec
  module Batteries
    # Our side of the database_cleaner battery. The public API lives under upstream's own
    # constant, ::DatabaseCleaner, loaded by its require paths (lib/compat).
    module DatabaseCleaner
      autoload :Wiring, 'fast_rspec/batteries/database_cleaner/wiring'

      class << self
        # Adapters choose a strategy as they load, so a strategy being set says nothing about
        # the user. Calls do: every public cleaner method reports here.
        def used_by_user! = @used_by_user = true

        def used_by_user? = @used_by_user ? true : false
      end
    end
  end
end
