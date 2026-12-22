# frozen_string_literal: true

module Faker
  class Locations
    class Australia < Base
      fetches_plural 'locations.australia', :location, :animal, :state
    end
  end
end
