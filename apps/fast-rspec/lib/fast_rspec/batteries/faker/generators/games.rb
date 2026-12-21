# frozen_string_literal: true

module Faker
  class Games
    class ClashOfClans < Base
      fetches_plural 'games.clash_of_clans', :troop, :rank, :defensive_building
    end

    class Control < Base
      fetches 'games.control', :character, :location, :object_of_power, :altered_item, :altered_world_event, :hiss,
              :the_board, :quote
    end

    class DnD < Base
      fetches_plural 'dnd', :alignment, :background, :language, :melee_weapon, :monster, :race, :ranged_weapon
      fetches 'dnd', city: 'cities', first_name: 'name.first_name', klass: 'klasses', last_name: 'name.last_name'

      class << self
        def name = "#{first_name} #{last_name}"

        def title_name = "#{first_name} #{fetch('dnd.name.title')}"
      end
    end

    class Dota < Base
      fetches 'games.dota', :building, :hero, :item, :team, :player

      def self.quote(hero: 'abaddon') = fetch("games.dota.#{hero}.quote")
    end

    class ElderScrolls < Base
      fetches 'games.elder_scrolls', :race, :city, :creature, :region, :dragon, :first_name, :last_name, :weapon,
              :jewelry

      def self.name = "#{first_name} #{last_name}"
    end

    class Fallout < Base
      fetches_plural 'games.fallout', :character, :faction, :location, :quote
    end

    class FinalFantasyXIV < Base
      fetches_plural 'games.final_fantasy_xiv', :character, :job, :race, :data_center, :zone
    end

    class HalfLife < Base
      fetches 'games.half_life', :character, :enemy, :location
    end

    class Heroes < Base
      fetches_plural 'heroes', :name, :artifact
      fetches 'heroes', specialty: 'specialties', klass: 'klasses'
    end

    class HeroesOfTheStorm < Base
      fetches_plural 'heroes_of_the_storm', :battleground, :class_name, :quote
      fetches 'heroes_of_the_storm', hero: 'heroes'
    end

    class LeagueOfLegends < Base
      fetches 'games.league_of_legends', :champion, :location, :quote, :summoner_spell, :masteries, :rank
    end

    class Minecraft < Base
      fetches_plural 'games.minecraft', :block, :item, :mob
      fetches 'games.minecraft', :achievement, :biome, :enchantment, :game_mode, :status_effect
    end

    class Myst < Base
      fetches_plural 'games.myst', :game, :creature, :age, :character, :quote
    end

    class Overwatch < Base
      fetches_plural 'games.overwatch', :location, :quote
      fetches 'games.overwatch', hero: 'heroes'
    end

    class Pokemon < Base
      fetches_plural 'games.pokemon', :name, :location, :move
    end

    class SonicTheHedgehog < Base
      fetches 'games.sonic_the_hedgehog', :character, :zone, :game
    end

    class StreetFighter < Base
      fetches_plural 'games.street_fighter', :character, :stage, :quote, :move
    end

    class SuperMario < Base
      fetches_plural 'games.super_mario', :character, :game, :location
    end

    class SuperSmashBros < Base
      fetches 'games.super_smash_bros', :fighter, :stage
    end

    class Tarkov < Base
      TRADERS = %w[prapor therapist skier peacekeeper mechanic ragman jaeger fence].freeze
      private_constant :TRADERS

      fetches 'tarkov.quests', prapor_quest: 'prapor', therapist_quest: 'therapist', skier_quest: 'skier',
                               peacekeeper_quest: 'peacekeeper', mechanic_quest: 'mechanic', ragman_quest: 'ragman',
                               jaeger_quest: 'jaeger', fence_quest: 'fence'
      fetches 'tarkov', location: 'locations', trader: 'traders', item: 'items', weapon: 'weapons', boss: 'bosses',
                        faction: 'factions'

      # Ignores Faker::Config.random, as upstream: see Bank for why that stays.
      def self.quest = fetch("tarkov.quests.#{TRADERS.sample}")
    end

    class Touhou < Base
      flexible :touhou

      fetches_plural 'games.touhou', :game, :character, :location, :spell_card, :song
    end

    class WarhammerFantasy < Base
      fetches_plural 'games.warhammer_fantasy', :hero, :quote, :location, :faction, :creature
    end

    class Witcher < Base
      fetches_plural 'games.witcher', :character, :witcher, :school, :location, :quote, :monster, :sign, :potion,
                     :book
    end

    class WorldOfWarcraft < Base
      fetches_plural 'games.world_of_warcraft', :hero, :class_name, :race, :quote
    end

    class Zelda < Base
      flexible :zelda

      fetches_plural 'games.zelda', :game, :character, :location, :item
    end
  end
end
