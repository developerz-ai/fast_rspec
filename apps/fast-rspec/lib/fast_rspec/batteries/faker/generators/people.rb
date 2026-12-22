# frozen_string_literal: true

module Faker
  class Blood < Base
    flexible :blood

    fetches 'blood', :type, :rh_factor
    parses 'blood', :group
  end

  class Demographic < Base
    fetches 'demographic', :race, :educational_attainment, :demonym, :marital_status, :sex

    def self.height(unit: :metric)
      case unit
      when :imperial then rand_in_range(57, 86).divmod(12).then { |feet, inches| "#{feet} ft, #{inches} in" }
      when :metric then rand_in_range(1.45, 2.13).round(2).to_s
      end
    end
  end

  class Gender < Base
    fetches_plural 'gender', :type, :binary_type, :short_binary_type
  end

  class Hobby < Base
    flexible :hobby

    fetches 'hobby', :activity
  end

  class Job < Base
    flexible :job

    parses 'job', :title
    fetches 'job', :position, :field, key_skill: 'key_skills'
  end

  class Name < Base
    flexible :name

    parses 'name', :name, :name_with_middle, :last_name
    fetches 'name', :male_first_name, :female_first_name, :neutral_first_name, :prefix, :suffix

    class << self
      # Upstream parses once to see whether the locale has a template, and again for the value.
      # Both draw, so both stay.
      def first_name
        parse('name.first_name').empty? ? fetch('name.first_name') : parse('name.first_name')
      end

      def initials(number: 3) = Array.new(number) { rand(65..90).chr }.join

      alias first_name_men male_first_name
      alias masculine_name male_first_name
      alias first_name_women female_first_name
      alias feminine_name female_first_name
      alias first_name_neutral neutral_first_name
      alias gender_neutral_first_name neutral_first_name
      alias middle_name last_name
    end
  end

  class Nation < Base
    flexible :nation

    fetches 'nation', :nationality, :language, :capital_city
    fetches 'team', national_sport: 'sport'

    def self.flag = sample(translate('faker.nation.flag')).pack('C*').force_encoding('utf-8')
  end

  class PhoneNumber < Base
    parses 'phone_number', phone_number: 'formats'
    parses 'cell_phone', cell_phone: 'formats'
    fetches 'phone_number', :area_code, :exchange_code

    class << self
      def country_code = "+#{fetch('phone_number.country_code')}"

      def phone_number_with_country_code = "#{country_code} #{phone_number}"

      def cell_phone_with_country_code = "#{country_code} #{cell_phone}"

      def cell_phone_in_e164 = cell_phone_with_country_code.delete('^+0-9')

      def subscriber_number(length: 4)
        unless length.is_a?(Integer) && length <= 10
          raise ArgumentError, 'length must be an Integer and be lesser than 10'
        end

        rand((10**(length - 1))..((10**length) - 1)).to_s
      end
      alias extension subscriber_number
    end
  end

  class Relationship < Base
    flexible :relationship

    fetches 'relationship', :in_law, :spouse, :parent, :sibling

    def self.familial(connection: nil)
      fetch_choice('relationship.familial', connection) do |connections|
        "Familial connections can be left blank or #{connections.join(', ')}"
      end
    end
  end
end
