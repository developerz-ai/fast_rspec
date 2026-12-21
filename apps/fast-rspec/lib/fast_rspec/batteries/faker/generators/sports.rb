# frozen_string_literal: true

module Faker
  class Sports
    class Basketball < Base
      fetches_plural 'basketball', :team, :player, :position
      fetches 'basketball', coach: 'coaches'
    end

    class Chess < Base
      fetches_plural 'chess', :player, :tournament, :opening, :title

      class << self
        def federation = Address.country_code_long

        def rating(from: 2000, to: 2900) = rand_in_range(from, to)
      end
    end

    class Football < Base
      fetches_plural 'football', :team, :player, :competition, :position
      fetches 'football', coach: 'coaches'
    end

    class Mountaineering < Base
      fetches 'mountaineering', :mountaineer
    end

    class Volleyball < Base
      fetches 'volleyball', :team, :player, :coach, :position, :formation
    end
  end
end
