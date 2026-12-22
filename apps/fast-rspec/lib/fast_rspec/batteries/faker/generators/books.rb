# frozen_string_literal: true

module Faker
  class Books
    class CultureSeries < Base
      flexible :culture_series

      fetches_plural 'culture_series', :book, :culture_ship, :culture_ship_class_abv, :civ, :planet
      fetches 'culture_series', culture_ship_class: 'culture_ship_classes'
    end

    class Dune < Base
      fetches_plural 'dune', :character, :title, :planet
      fetches 'dune', city: 'cities'

      class << self
        def quote(character: nil)
          fetch_choice('dune.quotes', character) do |characters|
            "Characters quoted can be left blank or #{characters.join(', ')}"
          end
        end

        def saying(source: nil)
          fetch_choice('dune.sayings', source) do |sources|
            "Sources quoted in sayings can be left blank or #{sources.join(', ')}"
          end
        end
      end
    end

    class Lovecraft < Base
      extend FastRspec::Batteries::Faker::SpacedWords

      fetches 'lovecraft', :location, :deity, :tome

      class << self
        def fhtagn(number: 1) = Array.new(number) { fetch('lovecraft.fhtagn') }.join('. ')

        def word = spaceless_word('lovecraft.words')

        def words(number: 3, spaces_allowed: false)
          words_from(translate('faker.lovecraft.words'), number, spaces_allowed)
        end

        def sentence(word_count: 4, random_words_to_add: 6, open_compounds_allowed: true)
          count = word_count + rand(random_words_to_add.to_i)
          "#{words(number: count, spaces_allowed: open_compounds_allowed).join(' ').capitalize}."
        end

        def sentences(number: 3) = 1.upto(resolve(number)).map { sentence(word_count: 3) }

        def paragraph(sentence_count: 3, random_sentences_to_add: 3)
          sentences(number: resolve(sentence_count) + rand(random_sentences_to_add.to_i)).join(' ')
        end

        def paragraphs(number: 3) = 1.upto(resolve(number)).map { paragraph(sentence_count: 3) }

        def paragraph_by_chars(characters: 256)
          text_of_length(characters) { paragraph(sentence_count: 3) }
        end
      end
    end

    class TheKingkillerChronicle < Base
      fetches_plural 'books.the_kingkiller_chronicle', :book, :character, :creature, :location
    end
  end
end
