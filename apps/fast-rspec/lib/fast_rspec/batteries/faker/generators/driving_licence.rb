# frozen_string_literal: true

module Faker
  class InvalidStatePassed < StandardError
    def initialize(msg = 'Invalid state code passed') = super
  end

  class DrivingLicence < Base
    GB_PADDING = '9999'
    NI_CHANCE = 0.03 # Northern Ireland's share of the UK population

    class << self
      def british_driving_licence(last_name: Faker::Name.last_name, initials: Faker::Name.initials,
                                  gender: random_gender,
                                  date_of_birth: Faker::Date.birthday(min_age: 18, max_age: 65))
        month = date_of_birth.month + (gender == :female ? 50 : 0)
        decade, year = date_of_birth.strftime('%y').chars
        [
          gb_licence_padding(last_name, 5), decade, format('%02d', month), date_of_birth.strftime('%d'), year,
          gb_licence_padding(initials, 2), rand(1..9), sample(self::ULetters), sample(self::ULetters)
        ].join
      end

      def northern_irish_driving_licence = Faker::Number.number(digits: 8).to_s

      def uk_driving_licence(...)
        rand < NI_CHANCE ? northern_irish_driving_licence : british_driving_licence(...)
      end

      def usa_driving_licence(state = 'California')
        bothify(fetch("driving_licence.usa.#{state.to_s.strip.downcase.tr(' ', '_')}"))
      rescue FastRspec::Batteries::Faker::Translations.missing
        raise InvalidStatePassed, "Invalid state code passed for USA, '#{state}'"
      end

      private

      def random_gender = sample(%i[male female])

      def gb_licence_padding(str, num_chars) = "#{str.upcase.delete('^A-Z')}#{GB_PADDING}"[0, num_chars]
    end
  end
end
