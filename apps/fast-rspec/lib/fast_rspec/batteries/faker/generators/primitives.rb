# frozen_string_literal: true

module Faker
  class Alphanumeric < Base
    ALPHANUMS = (LLetters + Numbers).freeze

    class << self
      def alpha(number: 32) = characters(self::LLetters, resolve(number).to_i).join

      def alphanumeric(number: 32, min_alpha: 0, min_numeric: 0)
        count = resolve(number).to_i
        return '' if count < 1

        raise ArgumentError, 'min_alpha must be greater than or equal to 0' if min_alpha.negative?
        raise ArgumentError, 'min_numeric must be greater than or equal to 0' if min_numeric.negative?
        return characters(ALPHANUMS, count).join if min_alpha.zero? && min_numeric.zero?

        free = count - min_alpha - min_numeric
        raise ArgumentError, 'min_alpha + min_numeric must be <= number' if free.negative?

        drawn = characters(self::LLetters,
                           min_alpha) + characters(self::Numbers, min_numeric) + characters(ALPHANUMS, free)
        shuffle!(drawn).join
      end

      private

      def characters(from, count) = 1.upto(count).map { sample(from) }
    end
  end

  class Boolean < Base
    def self.boolean(true_ratio: 0.5) = rand < true_ratio
  end

  class Number < Base
    class << self
      def number(digits: 10)
        return if digits < 1
        return rand(0..9) if digits == 1

        "#{non_zero_digit}#{random_digits(digits - 1)}".to_i
      end

      def leading_zero_number(digits: 10) = "0#{random_digits(digits - 1)}"

      def decimal_part(digits: 10)
        return leading_zero_number(digits: digits) if digits <= 1

        last = non_zero_digit
        "#{leading_zero_number(digits: digits - 1)}#{last}"
      end

      # The last decimal is never zero, so the number keeps its precision.
      def decimal(l_digits: 5, r_digits: 2)
        "#{number(digits: l_digits)}.#{random_digits(r_digits - 1)}#{non_zero_digit}".to_f
      end

      def non_zero_digit = rand(1..9)

      def digit = rand(10)

      def hexadecimal(digits: 6) = Array.new(digits) { rand(16).to_s(16) }.join

      def binary(digits: 4) = Array.new(digits) { rand(2) }.join

      # Box-Muller transform.
      def normal(mean: 1, standard_deviation: 1)
        theta = 2 * Math::PI * rand
        rho = Math.sqrt(-2 * Math.log(1 - rand))
        mean + (standard_deviation * rho * Math.cos(theta))
      end

      def between(from: 1.00, to: 5000.00) = Base.rand_in_range(from, to)

      def within(range: 1.00..5000.00) = between(from: range.min, to: range.max)

      def positive(from: 1.00, to: 5000.00)
        number = between(from: from, to: to)
        number.positive? ? number : -number
      end

      def negative(from: -5000.00, to: -1.00)
        number = between(from: from, to: to)
        number.negative? ? number : -number
      end

      private

      def random_digits(count) = 1.upto(count).map { digit }.join
    end
  end

  class String < Base
    class << self
      # Valid UTF-8 from the whole Unicode range, with a random share of spaces.
      def random(length: 32)
        count = pick_length(length)
        ratio = sample([2, *[3] * 5, *[5] * 17, *[7] * 11, 11, 191])
        1.upto(count.to_i).map { sample([' ', *[utf8_character] * ratio]) }.join
      end

      private

      # Nested collections of lengths are allowed.
      def pick_length(length) = length.is_a?(Enumerable) ? pick_length(sample(length.to_a)) : length

      # Printable ASCII, all of ASCII, then the code points below and above the surrogates.
      def utf8_character
        sample([rand(32..90), rand(128), rand(0xd800), rand(0xe000..0x10ffff)]).chr(Encoding::UTF_8)
      end
    end
  end

  class Types < Base
    CHARACTERS = [*'0'..'9', *'a'..'z'].freeze
    SIMPLE_TYPES = %i[string fixnum].freeze
    COMPLEX_TYPES = %i[hash array].freeze

    class << self
      def rb_string(words: 1) = sample_words(translate('faker.lorem.words'), resolve(words)).join(' ')

      def character = sample(CHARACTERS)

      def rb_integer(from: 0, to: 100) = rand(from..to).to_i

      def rb_hash(number: 1, type: -> { random_type })
        Lorem.words(number: number * 2).uniq.first(number).to_h { |key| [key.to_sym, value_of(type)] }
      end

      def complex_rb_hash(number: 1) = rb_hash(number: number, type: -> { random_complex_type })

      def rb_array(len: 1, type: -> { random_type }) = Array.new(len) { value_of(type) }

      def random_type = random_value(SIMPLE_TYPES)

      def random_complex_type = random_value(SIMPLE_TYPES + COMPLEX_TYPES)

      private

      def value_of(type) = type.is_a?(Proc) ? type.call : type

      def random_value(types)
        case types[rand(0..(types.length - 1))]
        when :string then rb_string
        when :fixnum then rb_integer
        when :hash then rb_hash
        when :array then rb_array
        end
      end
    end
  end
end
