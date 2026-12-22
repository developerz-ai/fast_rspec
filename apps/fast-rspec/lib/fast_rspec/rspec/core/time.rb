# frozen_string_literal: true

module RSpec
  module Core
    # Clock captured at load, so examples that stub ::Time.now cannot distort run times.
    class Time
      CLOCK = ::Time.method(:now)
      private_constant :CLOCK

      def self.now = CLOCK.call
    end
  end
end
