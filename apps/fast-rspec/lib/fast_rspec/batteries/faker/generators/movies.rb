# frozen_string_literal: true

module Faker
  class Movies
    # Quotes by character, for films whose characters go by several names.
    module CharacterQuotes
      private

      def fetch_quote(film, character)
        if character
          spelling = character.to_s.downcase
          spellings = translate("faker.#{film}.alternate_character_spellings")
          character = spellings.find { |_name, others| others.include?(spelling) }&.first || spelling
        end
        fetch_choice("#{film}.quotes", character) do |characters|
          "Character for quotes can be left blank or #{characters.join(', ')}"
        end
      end
    end
    private_constant :CharacterQuotes

    class Avatar < Base
      fetches_plural 'avatar', :character, :date, :quote
    end

    class BackToTheFuture < Base
      fetches_plural 'back_to_the_future', :character, :date, :quote
    end

    class Departed < Base
      fetches_plural 'departed', :actor, :character, :quote
    end

    class Ghostbusters < Base
      fetches_plural 'ghostbusters', :actor, :character, :quote
    end

    class Hackers < Base
      fetches_plural 'hackers', :character, :handle, :quote
    end

    class HarryPotter < Base
      fetches_plural 'harry_potter', :character, :location, :quote, :book, :house, :spell
    end

    class HitchhikersGuideToTheGalaxy < Base
      fetches_plural 'hitchhikers_guide_to_the_galaxy', :character, :location, :planet, :quote, :specie, :starship
      fetches 'hitchhikers_guide_to_the_galaxy', :marvin_quote
    end

    class Hobbit < Base
      fetches 'tolkien.hobbit', :character, :thorins_company, :quote, :location
    end

    class HowToTrainYourDragon < Base
      fetches_plural 'how_to_train_your_dragon', :character, :location, :dragon
    end

    class Lebowski < Base
      fetches_plural 'lebowski', :actor, :character, :quote
    end

    class LordOfTheRings < Base
      fetches_plural 'tolkien.lord_of_the_rings', :character, :location, :quote
    end

    class PrincessBride < Base
      fetches_plural 'princess_bride', :character, :quote
    end

    class StarWars < Base
      extend CharacterQuotes

      lists 'star_wars', :call_numbers, :call_squadrons, :characters, :droids, :planets, :species, :vehicles,
            :wookiee_words

      class << self
        def call_squadron = sample(call_squadrons)

        def call_sign = numerify(parse('star_wars.call_sign'))

        def call_number = sample(call_numbers)

        def character = sample(characters)

        def droid = sample(droids)

        def planet = sample(planets)

        def specie = sample(species)

        def vehicle = sample(vehicles)

        def wookiee_sentence
          words = [sample(wookiee_words).capitalize]
          rand(0..10).times { words << sample(wookiee_words) }
          "#{words.join(' ')}#{sample(['.', '?', '!'])}"
        end
        alias wookie_sentence wookiee_sentence
        alias wookie_words wookiee_words

        def quote(character: nil) = fetch_quote('star_wars', character)
      end
    end

    class TheRoom < Base
      fetches_plural 'the_room', :actor, :character, :location, :quote
    end

    class Tron < Base
      extend CharacterQuotes

      lists 'tron', :games, :locations, :taglines, :vehicles, programs: 'characters.programs',
                                                              users: 'characters.users'

      class << self
        def character = sample(characters)

        def characters = translate('faker.tron.characters').values.flatten

        def game = sample(games)

        def location = sample(locations)

        def program = sample(programs)

        def tagline = sample(taglines)

        def user = sample(users)

        def vehicle = sample(vehicles)

        def quote(character: nil) = fetch_quote('tron', character)
      end
    end

    class VForVendetta < Base
      fetches_plural 'v_for_vendetta', :character, :quote
      fetches 'v_for_vendetta', speech: 'speeches'
    end
  end
end
