# frozen_string_literal: true

module Faker
  class Hipster < Base
    extend FastRspec::Batteries::Faker::SpacedWords

    class << self
      def word = spaceless_word('hipster.words')

      def words(number: 3, supplemental: false, spaces_allowed: false)
        list = translate('faker.hipster.words')
        list += translate('faker.lorem.words') if supplemental
        words_from(list, number, spaces_allowed)
      end

      def sentence(word_count: 4, supplemental: false, random_words_to_add: 6, open_compounds_allowed: true)
        count = word_count + rand(random_words_to_add.to_i)
        words = words(number: count, supplemental: supplemental, spaces_allowed: open_compounds_allowed)
        "#{words.join(' ').capitalize}."
      end

      def sentences(number: 3, supplemental: false)
        1.upto(resolve(number)).map { sentence(word_count: 3, supplemental: supplemental) }
      end

      def paragraph(sentence_count: 3, supplemental: false, random_sentences_to_add: 3)
        count = resolve(sentence_count) + rand(random_sentences_to_add.to_i)
        sentences(number: count, supplemental: supplemental).join(' ')
      end

      def paragraphs(number: 3, supplemental: false)
        1.upto(resolve(number)).map { paragraph(sentence_count: 3, supplemental: supplemental) }
      end

      def paragraph_by_chars(characters: 256, supplemental: false)
        text_of_length(characters) { paragraph(sentence_count: 3, supplemental: supplemental) }
      end
    end
  end

  class Lorem < Base
    extend FastRspec::Batteries::Faker::SpacedWords

    class << self
      def word(exclude_words: nil) = words(number: 1, exclude_words: exclude_words).first

      def words(number: 3, supplemental: false, exclude_words: nil)
        count = resolve(number)
        list = translate('faker.lorem.words')
        list += translate('faker.lorem.supplemental') if supplemental
        list -= exclude_words.is_a?(::String) ? exclude_words.split(', ') : exclude_words if exclude_words
        sample_words(list, count)
      end

      def character = sample(Types::CHARACTERS)

      def characters(number: 255, min_alpha: 0, min_numeric: 0)
        Alphanumeric.alphanumeric(number: number, min_alpha: min_alpha, min_numeric: min_numeric)
      end

      def multibyte = sample(translate('faker.lorem.multibyte')).pack('C*').force_encoding('utf-8')

      def sentence(word_count: 4, supplemental: false, random_words_to_add: 0, exclude_words: nil)
        count = word_count + rand(random_words_to_add.to_i)
        words = words(number: count, supplemental: supplemental, exclude_words: exclude_words)
        "#{words.join(locale_space).capitalize}#{punctuation('period', '.')}"
      end

      def sentences(number: 3, supplemental: false, exclude_words: nil)
        1.upto(resolve(number)).map do
          sentence(word_count: 3, supplemental: supplemental, exclude_words: exclude_words)
        end
      end

      def paragraph(sentence_count: 3, supplemental: false, random_sentences_to_add: 0, exclude_words: nil)
        count = resolve(sentence_count) + rand(random_sentences_to_add.to_i)
        sentences(number: count, supplemental: supplemental, exclude_words: exclude_words).join(locale_space)
      end

      def paragraphs(number: 3, supplemental: false, exclude_words: nil)
        1.upto(resolve(number)).map do
          paragraph(sentence_count: 3, supplemental: supplemental, exclude_words: exclude_words)
        end
      end

      def paragraph_by_chars(number: 256, supplemental: false)
        text_of_length(number) { paragraph(sentence_count: 3, supplemental: supplemental) }
      end

      def question(word_count: 4, supplemental: false, random_words_to_add: 0, exclude_words: nil)
        count = word_count + rand(random_words_to_add)
        words = words(number: count, supplemental: supplemental, exclude_words: exclude_words)
        "#{words.join(' ').capitalize}#{punctuation('question_mark', '?')}"
      end

      def questions(number: 3, supplemental: false, exclude_words: nil)
        1.upto(resolve(number)).map do
          question(word_count: 3, supplemental: supplemental, exclude_words: exclude_words)
        end
      end

      private

      def locale_space = punctuation('space', ' ')

      def punctuation(name, default) = translate("faker.lorem.punctuation.#{name}") || default
    end
  end
end
