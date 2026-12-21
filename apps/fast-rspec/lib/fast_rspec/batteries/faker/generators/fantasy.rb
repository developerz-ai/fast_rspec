# frozen_string_literal: true

module Faker
  class Fantasy
    class Tolkien < Base
      flexible :tolkien

      fetches_plural 'tolkien', :character, :location, :race, :poem
    end
  end
end
