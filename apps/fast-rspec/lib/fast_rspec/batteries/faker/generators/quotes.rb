# frozen_string_literal: true

module Faker
  class Quotes
    class Chiquito < Base
      fetches_plural 'chiquito', :expression, :term, :joke, :sentence
    end

    class Rajnikanth < Base
      flexible :rajnikanth

      fetches 'rajnikanth', :joke
    end

    class Shakespeare < Base
      fetches 'shakespeare', hamlet_quote: 'hamlet', as_you_like_it_quote: 'as_you_like_it',
                             king_richard_iii_quote: 'king_richard_iii', romeo_and_juliet_quote: 'romeo_and_juliet'

      fetches 'shakespeare', :hamlet, :as_you_like_it, :king_richard_iii, :romeo_and_juliet
    end
  end
end
