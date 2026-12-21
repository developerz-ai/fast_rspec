# frozen_string_literal: true

module Faker
  class Religion
    class Bible < Base
      flexible :bible

      fetches 'bible', :character, :location, :quote
    end
  end
end
