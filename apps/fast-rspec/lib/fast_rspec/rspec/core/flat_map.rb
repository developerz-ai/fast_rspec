# frozen_string_literal: true

module RSpec
  module Core
    # Kept because third-party formatters call it.
    module FlatMap
      module_function

      def flat_map(array, &)
        array.flat_map(&)
      end
    end
  end
end
