# frozen_string_literal: true

module RSpec
  module Core
    # Each adapter connects a library for test doubles to the life cycle of an example.
    module MockingAdapters
      module Null
        def setup_mocks_for_rspec; end
        def verify_mocks_for_rspec; end
        def teardown_mocks_for_rspec; end
      end
    end
  end
end
