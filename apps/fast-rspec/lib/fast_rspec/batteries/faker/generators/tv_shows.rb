# frozen_string_literal: true

module Faker
  class TvShows
    class AquaTeenHungerForce < Base
      flexible :aqua_teen_hunger_force

      fetches 'aqua_teen_hunger_force', :character, :quote
    end

    class Archer < Base
      flexible :archer

      fetches_plural 'archer', :character, :location, :quote
    end

    class BigBangTheory < Base
      flexible :big_bang_theory

      fetches_plural 'big_bang_theory', :character, :quote
    end

    class BojackHorseman < Base
      flexible :bojack_horseman

      fetches_plural 'bojack_horseman', :character, :tongue_twister, :quote
    end

    class BreakingBad < Base
      flexible :breaking_bad

      fetches 'breaking_bad', :character, :episode
    end

    class BrooklynNineNine < Base
      flexible :brooklyn_nine_nine

      fetches_plural 'brooklyn_nine_nine', :character, :quote
    end

    class Buffy < Base
      flexible :buffy

      fetches_plural 'buffy', :character, :quote, :actor, :big_bad, :episode
    end

    class Community < Base
      flexible :community

      fetches 'community', :characters, :quotes
    end

    class DrWho < Base
      flexible :dr_who

      fetches_plural 'dr_who', :the_doctor, :actor, :catch_phrase, :quote, :villain, :specie
      fetches 'dr_who', :character
    end

    class DumbAndDumber < Base
      flexible :dumb_and_dumber

      fetches_plural 'dumb_and_dumber', :actor, :character, :quote
    end

    class FamilyGuy < Base
      flexible :family_guy

      fetches 'family_guy', :character, :location, :quote
    end

    class FinalSpace < Base
      flexible :final_space

      fetches_plural 'final_space', :character, :vehicle, :quote
    end

    class Friends < Base
      flexible :friends

      fetches_plural 'friends', :character, :location, :quote
    end

    class Futurama < Base
      flexible :futurama

      fetches_plural 'futurama', :character, :location, :quote, :hermes_catchphrase
    end

    class GameOfThrones < Base
      flexible :game_of_thrones

      fetches_plural 'game_of_thrones', :character, :house, :quote, :dragon
      fetches 'game_of_thrones', city: 'cities'
    end

    class HeyArnold < Base
      flexible :hey_arnold

      fetches_plural 'hey_arnold', :character, :location, :quote
    end

    class HowIMetYourMother < Base
      flexible :how_i_met_your_mother

      fetches 'how_i_met_your_mother', :character, :catch_phrase, :high_five, :quote
    end

    class MichaelScott < Base
      fetches 'michael_scott', quote: 'quotes'
    end

    class NewGirl < Base
      flexible :new_girl

      fetches_plural 'new_girl', :character, :quote
    end

    class ParksAndRec < Base
      flexible :parks_and_rec

      fetches 'parks_and_rec', character: 'characters', city: 'cities'
    end

    class RickAndMorty < Base
      flexible :rick_and_morty

      fetches_plural 'rick_and_morty', :character, :location, :quote
    end

    class RuPaul < Base
      flexible :rupaul

      fetches_plural 'rupaul', :quote, :queen
    end

    class Seinfeld < Base
      flexible :seinfeld

      fetches 'seinfeld', :business, :character, :quote
    end

    class SiliconValley < Base
      flexible :silicon_valley

      fetches_plural 'silicon_valley', :character, :quote, :app, :invention, :motto, :url
      fetches 'silicon_valley', :email, company: 'companies'
    end

    class Simpsons < Base
      flexible :simpsons

      fetches_plural 'simpsons', :character, :location, :quote, :episode_title
    end

    class SouthPark < Base
      flexible :south_park

      fetches_plural 'south_park', :character, :quote
      fetches 'south_park', episode_name: 'episodes'
    end

    class Spongebob < Base
      flexible :spongebob

      fetches_plural 'spongebob', :character, :quote, :episode
    end

    class StarTrek < Base
      flexible :star_trek

      fetches 'star_trek', :character, :location, :specie, :villain
    end

    class Stargate < Base
      flexible :stargate

      fetches_plural 'stargate', :character, :planet, :quote
    end

    class StrangerThings < Base
      flexible :stranger_things

      fetches 'stranger_things', :quote, :character
    end

    class Suits < Base
      flexible :suits

      fetches_plural 'suits', :character, :quote
    end

    class Supernatural < Base
      fetches 'supernatural', :character, :creature, :weapon
    end

    class TheExpanse < Base
      flexible :the_expanse

      fetches_plural 'the_expanse', :character, :quote, :location, :ship
    end

    class TheFreshPrinceOfBelAir < Base
      flexible :the_fresh_prince_of_bel_air

      fetches_plural 'the_fresh_prince_of_bel_air', :character, :actor, :quote
    end

    class TheITCrowd < Base
      flexible :the_it_crowd

      fetches_plural 'the_it_crowd', :actor, :character, :email, :quote
    end

    class TheOffice < Base
      flexible :the_office

      fetches_plural 'the_office', :character, :quote
    end

    class TheThickOfIt < Base
      flexible :the_thick_of_it

      fetches_plural 'the_thick_of_it', :character, :department, :position
    end

    class TwinPeaks < Base
      flexible :twin_peaks

      fetches_plural 'twin_peaks', :character, :location, :quote
    end

    class VentureBros < Base
      flexible :venture_bros

      fetches 'venture_bros', :character, :organization, :vehicle, :quote
    end
  end
end
