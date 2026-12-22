# frozen_string_literal: true

require_relative '../minitest'

module Minitest
  # -Werror: a warning fails the test that caused it.
  module ErrorOnWarning
    def warn(message, category: nil)
      raise UnexpectedWarning, category ? "[#{category}] #{message}" : message
    end
  end

  ::Warning.singleton_class.prepend(ErrorOnWarning)
end
