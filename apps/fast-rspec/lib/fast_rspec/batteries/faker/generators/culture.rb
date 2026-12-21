# frozen_string_literal: true

module Faker
  class Ancient < Base
    fetches 'ancient', :god, :primordial, :titan, :hero
  end

  class Artist < Base
    fetches 'artist', name: 'names'
  end

  class Book < Base
    flexible :book

    fetches 'book', :title, :publisher, :genre
    parses 'book', :author
  end

  class ChuckNorris < Base
    flexible :chuck_norris

    fetches 'chuck_norris', :fact
  end

  class Cosmere < Base
    flexible :cosmere

    fetches_plural 'cosmere', :aon, :shard_world, :shard, :surge, :metal, :allomancer, :feruchemist, :herald, :spren
    fetches 'cosmere', knight_radiant: 'knights_radiant'
  end

  class DcComics < Base
    fetches 'dc_comics', :hero, :heroine, :villain, :name, :title
  end

  class Emotion < Base
    fetches 'emotion', :noun, :adjective
  end

  class Esport < Base
    fetches_plural 'esport', :player, :team, :league, :event, :game
  end

  class Game < Base
    flexible :game

    fetches 'game', :title, :genre, :platform
  end

  class GreekPhilosophers < Base
    fetches_plural 'greek_philosophers', :name, :quote
  end

  class Kpop < Base
    fetches 'kpop', :i_groups, :ii_groups, :iii_groups, :girl_groups, :boy_bands, :solo
  end

  class Movie < Base
    fetches 'movie', :title, :quote
  end

  class Quote < Base
    fetches 'quote', :famous_last_words, :jack_handey, :matz, :most_interesting_man_in_the_world, :robin,
            :singular_siegler, :yoda, :fortune_cookie, :mitch_hedberg
  end

  class SlackEmoji < Base
    fetches 'slack_emoji', :people, :nature, :food_and_drink, :celebration, :activity, :travel_and_places,
            :objects_and_symbols, :custom
    parses 'slack_emoji', :emoji
  end

  class Sport < Base
    fetches 'sport', summer_olympics_sport: 'summer_olympics', winter_olympics_sport: 'winter_olympics',
                     summer_paralympics_sport: 'summer_paralympics', winter_paralympics_sport: 'winter_paralympics',
                     unusual_sport: 'unusual', ancient_olympics_sport: 'ancient_olympics'

    def self.sport(include_ancient: false, include_unusual: false)
      kinds = %w[summer_olympics summer_paralympics winter_olympics winter_paralympics]
      kinds << 'ancient_olympics' if include_ancient
      kinds << 'unusual' if include_unusual
      sample(kinds.flat_map { |kind| fetch_all("sport.#{kind}") })
    end
  end

  class Superhero < Base
    fetches 'superhero', :power, :prefix, :suffix, :descriptor
    parses 'superhero', :name
  end

  class Team < Base
    flexible :team

    parses 'team', :name
    fetches 'team', :creature, :sport, :mascot
    fetches 'address', :state
  end

  class Theater < Base
    fetches 'theater', :adult_musical, :kids_musical, :play
  end

  class WorldCup < Base
    fetches_plural 'world_cup', :team, :stadium
    fetches 'world_cup', city: 'cities'

    class << self
      def group(group: 'group_A') = fetch("world_cup.groups.#{group}")

      def roster(country: 'Egypt', type: 'coach') = fetch("world_cup.rosters.#{country}.#{type}")
    end
  end
end
