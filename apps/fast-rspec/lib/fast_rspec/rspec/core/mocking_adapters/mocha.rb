# frozen_string_literal: true

require 'mocha/api'

module RSpec
  module Core
    module MockingAdapters
      module Mocha
        include ::Mocha::API

        def self.framework_name = :mocha

        def setup_mocks_for_rspec
          mocha_setup
        end

        def verify_mocks_for_rspec
          mocha_verify
        end

        def teardown_mocks_for_rspec
          mocha_teardown
        end
      end
    end
  end
end
