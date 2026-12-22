# frozen_string_literal: true

require 'minitest'
require 'minitest/assertions'

module RSpec
  module Core
    # Makes Minitest's assertions available in examples, for `config.expect_with :minitest`.
    module MinitestAssertionsAdapter
      include ::Minitest::Assertions
      # Minitest defines `skip` too; in an example it has to be ours.
      include ::RSpec::Core::Pending

      # Minitest counts assertions through this accessor.
      attr_writer :assertions

      def assertions
        @assertions ||= 0
      end
    end
  end
end
