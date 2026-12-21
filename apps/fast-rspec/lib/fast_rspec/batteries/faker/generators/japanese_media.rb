# frozen_string_literal: true

module Faker
  class JapaneseMedia
    class Conan < Base
      fetches_plural 'conan', :character, :gadget, :vehicle
    end

    class CowboyBebop < Base
      fetches 'cowboy_bebop', :character, :episode, :song, :quote
    end

    class Doraemon < Base
      fetches_plural 'doraemon', :character, :gadget, :location
    end

    class DragonBall < Base
      fetches_plural 'dragon_ball', :character, :race, :planet
    end

    class FullmetalAlchemistBrotherhood < Base
      fetches 'fullmetal_alchemist_brotherhood', character: 'characters', city: 'cities', country: 'countries'
    end

    class KamenRider < Base
      class UnavailableInEra < StandardError; end

      ERAS = %i[showa heisei reiwa].freeze

      class << self
        # Restricts the eras drawn from when a call names none.
        def eras=(new_eras)
          selected = ERAS & new_eras
          @eras = selected.empty? ? ERAS : selected
        end

        def kamen_rider(*eras) = from_eras(eras, :kamen_riders)

        def user(*eras) = from_eras(eras, :users)

        def series(*eras) = from_eras(eras, :series)

        # The Showa era had none.
        def collectible_device(*eras) = from_eras(eras, :collectible_devices, except: :showa)

        def transformation_device(*eras) = from_eras(eras, :transformation_devices)

        private

        def eras = @eras ||= ERAS

        # The era ignores Faker::Config.random, as upstream: see Bank for why that stays.
        def from_eras(wanted, field, except: nil)
          selected = ERAS & wanted
          selected = eras if selected.empty?
          selected -= [except]
          raise UnavailableInEra, "#{field} is unavailable in the selected eras." if selected.empty?

          fetch("kamen_rider.#{selected.sample}.#{field}")
        end
      end
    end

    class Naruto < Base
      fetches_plural 'naruto', :character, :village, :eye, :demon
    end

    class OnePiece < Base
      fetches_plural 'one_piece', :character, :sea, :island, :location, :quote
      fetches 'one_piece', :akuma_no_mi
    end

    class StudioGhibli < Base
      fetches_plural 'studio_ghibli', :character, :quote, :movie
    end

    class SwordArtOnline < Base
      fetches 'sword_art_online', :real_name, :game_name, :location, :item
    end
  end
end
