# frozen_string_literal: true

module FactoryBot
  # `self` inside callbacks and for helper calls made from attribute blocks.
  class SyntaxRunner
    include Syntax::Methods
  end
end
