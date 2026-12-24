# frozen_string_literal: true

module Faker
  # What every generator, ours or the user's, builds on.
  class Base
    Numbers = Array(0..9).freeze
    ULetters = Array('A'..'Z').freeze
    LLetters = Array('a'..'z').freeze
    Letters = (ULetters + LLetters).freeze

    DIGITS = Array('0'..'9').freeze
    private_constant :DIGITS

    class << self
      attr_reader :flexible_key

      # Replaces each `#` with a digit; the first is never zero unless asked for.
      def numerify(number_string, leading_zero: false)
        first = !leading_zero
        replace_each(number_string, '#') do
          digit = first ? rand(1..9) : rand(10)
          first = false
          DIGITS[digit]
        end
      end

      # Replaces each `?` with an uppercase letter.
      def letterify(letter_string) = replace_each(letter_string, '?') { sample(ULetters) }

      def bothify(string) = letterify(numerify(string))

      def generate(as_type, &) = ::PositionalGenerator.new(as_type, &).generate

      def regexify(reg) = FastRspec::Batteries::Faker::Regexify.new(reg, self).to_s

      # One of the values under `key`; a value written as `/regex/` becomes a string matching it.
      def fetch(key)
        value = sample(translate("faker.#{key}"))
        regex?(value) ? regexify(value) : value
      end

      # Every value under `key`.
      def fetch_all(key)
        values = translate("faker.#{key}")
        values = values.last if values.size <= 1
        !values.respond_to?(:sample) && regex?(values) ? regexify(values) : values
      end

      # Fetches a template and runs the generators it names: "#{first_name} #{Name.last_name}".
      # Text before the first token is dropped, as upstream does.
      def parse(key)
        template = fetch(key)
        tokens = FastRspec::Batteries::Faker::Template.tokens(template)
        return numerify(template) if tokens.empty?

        tokens.map do |token|
          owner = token.owner ? Faker.const_get(token.owner) : self
          "#{token.opening}#{token_value(owner, token.name)}#{token.rest}"
        end.join
      end

      def translate(*, locale: nil, **)
        FastRspec::Batteries::Faker::Translations.translate(*, locale: locale || Config.locale, **)
      end

      def with_locale(tmp_locale = nil, &)
        previous = Config.own_locale
        Config.locale = tmp_locale
        FastRspec::Batteries::Faker::Translations.with_locale(tmp_locale, &)
      ensure
        Config.locale = previous
      end

      def disable_enforce_available_locales(&)
        FastRspec::Batteries::Faker::Translations.without_enforcing(&)
      end

      # Lets locale files add methods: any key under `faker.<key>` answers as a class method.
      def flexible(key)
        @flexible_key = key
      end

      def rand_in_range(from, to)
        from, to = to, from if to < from
        rand(from..to)
      end

      # A random member of an Array or Range; anything else is already the value.
      def resolve(value)
        case value
        when Array then sample(value)
        when Range then rand(value)
        else value
        end
      end

      def unique(max_retries = 10_000) = @unique ||= UniqueGenerator.new(self, max_retries)

      def sample(list, num = nil)
        return list unless list.respond_to?(:sample)

        num ? list.sample(num, random: Config.random) : list.sample(random: Config.random)
      end

      def shuffle(list) = list.shuffle(random: Config.random)

      def shuffle!(list) = list.shuffle!(random: Config.random)

      def rand(max = nil)
        return Config.random.rand if max.nil?

        max.is_a?(Range) || max.to_i.positive? ? Config.random.rand(max) : 0
      end

      # No respond_to_missing?: which keys exist depends on the locale of the moment, so, as
      # upstream, only real methods are reported.
      def method_missing(name, *, &) # rubocop:disable Style/MissingRespondToMissing
        return super unless flexible_key

        translation = translate("faker.#{flexible_key}.#{name}")
        translation ? sample(translation) : super
      end

      private

      # Lookup tables: each name becomes a method reading `prefix.name`, or `prefix.<key>` when
      # it is renamed.
      def fetches(prefix, *names, **renamed) = define_lookups(:fetch, prefix, names, renamed)

      # Same, for keys that are the method name plus an "s".
      def fetches_plural(prefix, *names) = define_lookups(:fetch, prefix, [], names.to_h { |name| [name, "#{name}s"] })

      def parses(prefix, *names, **renamed) = define_lookups(:parse, prefix, names, renamed)

      def lists(prefix, *names, **renamed) = define_lookups(:fetch_all, prefix, names, renamed)

      def define_lookups(reader, prefix, names, renamed)
        names.to_h { |name| [name, name] }.merge(renamed).each do |name, key|
          path = "#{prefix}.#{key}"
          define_singleton_method(name) { __send__(reader, path) }
        end
      end

      # Fetches `path.choice`, the choice being random when nil. The block words the error for a
      # choice that is not among the keys it gets.
      def fetch_choice(path, choice)
        choices = translate("faker.#{path}").keys
        choice = choice.nil? ? sample(choices) : choice.to_sym
        choice = choice.downcase unless choices.include?(choice)
        raise ArgumentError, yield(choices) unless choices.include?(choice)

        fetch("#{path}.#{choice}")
      end

      # `count` random words; the list repeats when it is too short for them.
      def sample_words(list, count)
        list *= (count / list.length) + 1 if count >= list.length
        sample(list, count)
      end

      # Replaces each `mark` with what the block returns, left to right. Upstream's one gsub per
      # call costs twice this loop, but only in ASCII does Ruby know where the thousandth character is.
      def replace_each(string, mark, &)
        return string.gsub(mark, &) unless string.ascii_only?

        result = string.dup
        position = -1
        result[position] = yield while (position = result.index(mark, position + 1))
        result
      end

      def regex?(value) = value.is_a?(::String) && value.match?(%r{^/}) && value.match?(%r{/$})

      # A token names a method or, failing that, a key in the locale data of the same generator.
      def token_value(generator, name)
        return generator.__send__(name) if generator.respond_to?(name)

        scope = generator.to_s.split('::').last.gsub(/([a-z\d])([A-Z])/, '\1_\2').downcase
        fetch("#{scope}.#{name.downcase}")
      end
    end
  end
end
