# frozen_string_literal: true

module FastRspec
  module Batteries
    module Faker
      # Text from word lists that hold open compounds ("food truck"), for generators that
      # `extend` it.
      module SpacedWords
        private

        def spaceless_word(key)
          list = translate("faker.#{key}")
          loop do
            word = sample(list)
            return word unless word.match?(/\s/)
          end
        end

        # Random words; unless spaces are allowed, `word` replaces each compound.
        def words_from(list, number, spaces_allowed)
          words = sample_words(list, resolve(number))
          return words if spaces_allowed

          words.map { |chosen| chosen.match?(/\s/) ? word : chosen }
        end

        # Joins paragraphs from the block, then cuts them to `length` with a full stop.
        def text_of_length(length)
          text = yield
          text = "#{text} #{yield}" while text.length < length
          "#{text[0...(length - 1)]}."
        end
      end
    end
  end
end
