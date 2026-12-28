# frozen_string_literal: true

require 'prism' unless defined?(Ruby::Prism)

module FastRspec
  module Impact
    # Ruby has it since 3.3, as a gem in every bundle at first, and from 4.1 on as a part of itself.
    Prism = defined?(::Ruby::Prism) ? ::Ruby::Prism : ::Prism
  end
end
