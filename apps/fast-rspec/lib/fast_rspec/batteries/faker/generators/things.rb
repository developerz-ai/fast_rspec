# frozen_string_literal: true

module Faker
  class Adjective < Base
    flexible :adjective

    fetches 'adjective', :positive, :negative
  end

  class Appliance < Base
    fetches 'appliance', :brand, :equipment
  end

  class Beer < Base
    flexible :beer

    fetches 'beer', :name, :style, :hop, :yeast, malts: 'malt'

    class << self
      def ibu = "#{rand(10..100)} IBU"

      def alcohol = "#{rand(2.0..10.0).round(1)}%"

      def blg = "#{rand(5.0..20.0).round(1)}°Blg"
    end
  end

  class Camera < Base
    fetches 'camera', :brand, :model, :brand_with_model
  end

  class Cannabis < Base
    fetches_plural 'cannabis', :strain, :cannabinoid_abbreviation, :cannabinoid, :terpene, :medical_use,
                   :health_benefit, :type, :buzzword, :brand
    fetches 'cannabis', category: 'categories'
  end

  class Coffee < Base
    flexible :coffee

    parses 'coffee', :blend_name, :notes
    fetches 'coffee', :variety, :intensifier

    def self.origin
      country = fetch('coffee.country')
      "#{fetch("coffee.regions.#{country.split.join('_').downcase}")}, #{country}"
    end
  end

  class Compass < Base
    fetches 'compass.cardinal', cardinal: 'word', cardinal_abbreviation: 'abbreviation', cardinal_azimuth: 'azimuth'
    fetches 'compass.ordinal', ordinal: 'word', ordinal_abbreviation: 'abbreviation', ordinal_azimuth: 'azimuth'
    fetches 'compass.half-wind', half_wind: 'word', half_wind_abbreviation: 'abbreviation',
                                 half_wind_azimuth: 'azimuth'
    fetches 'compass.quarter-wind', quarter_wind: 'word', quarter_wind_abbreviation: 'abbreviation',
                                    quarter_wind_azimuth: 'azimuth'
    parses 'compass', :direction, :abbreviation, :azimuth
  end

  class Construction < Base
    fetches_plural 'construction', :material, :trade, :standard_cost_code, :role
    fetches 'construction', :heavy_equipment, subcontract_category: 'subcontract_categories'
  end

  # Upstream's empty namespace for the generators above.
  class Default; end # rubocop:disable Lint/EmptyClass

  class Dessert < Base
    flexible :dessert

    fetches 'dessert', :variety, :topping, :flavor
  end

  class Educator < Base
    flexible :educator

    parses 'educator', :university, :degree, :secondary_school, :primary_school, :campus
    fetches 'educator', :subject

    class << self
      alias course degree

      def course_name = numerify(parse('educator.course_name'))
    end
  end

  class Food < Base
    flexible :food

    fetches_plural 'food', :allergen, :description, :ingredient, :spice, :metric_measurement
    fetches 'food', :dish, :fruits, :vegetables, :ethnic_category

    def self.measurement = "#{fetch('food.measurement_sizes')} #{fetch('food.measurements')}"
  end

  class FunnyName < Base
    flexible :funny_name

    fetches 'funny_name', :name

    class << self
      def two_word_name = name_with { |name| name.count(' ') == 1 }

      def three_word_name = name_with { |name| name.count(' ') == 2 }

      def four_word_name = name_with { |name| name.count(' ') == 3 }

      def name_with_initial = name_with { |name| name.include?('.') }

      private

      def name_with(&) = sample(fetch_all('funny_name.name').select(&))
    end
  end

  class House < Base
    fetches 'house', :furniture, room: 'rooms'
  end

  class IndustrySegments < Base
    flexible :industry_segments

    fetches 'industry_segments', :industry, :super_sector, :sector, :sub_sector
  end

  class Marketing < Base
    flexible :marketing

    fetches 'marketing', :buzzwords
  end

  class Military < Base
    fetches 'military', :army_rank, :marines_rank, :navy_rank, :air_force_rank, :space_force_rank, :coast_guard_rank,
            :dod_paygrade
  end

  class Mountain < Base
    fetches 'mountain', :name, :range
  end

  class NatoPhoneticAlphabet < Base
    fetches 'nato_phonetic_alphabet', :code_word
  end

  class Restaurant < Base
    flexible :restaurant

    fetches 'restaurant', :type, :description, :review

    def self.name = bothify(parse('restaurant.name'))
  end

  class Science < Base
    BRANCHES = {
      empirical: %i[empirical_natural_basic empirical_natural_applied empirical_social_basic empirical_social_applied],
      formal: %i[formal_basic formal_applied],
      natural: %i[empirical_natural_basic empirical_natural_applied],
      social: %i[empirical_social_basic empirical_social_applied],
      basic: %i[empirical_natural_basic empirical_social_basic formal_basic],
      applied: %i[empirical_natural_applied empirical_social_applied formal_applied]
    }.freeze

    fetches 'science', :element, :element_symbol, :element_state, :element_subcategory, :scientist, :modifier

    class << self
      # A science in all the branches named; unknown names do not restrict.
      def science(*branches)
        fields = BRANCHES.values_at(*branches).compact.inject(BRANCHES.values.flatten.uniq, :&)
        raise ArgumentError, 'Filters do not match any sciences' if fields.empty?

        sample(fields.flat_map { |field| translate("faker.science.branch.#{field}") })
      end

      def tool(simple: false)
        tool = fetch('science.tool')
        return tool if simple

        loop { break unless tool.start_with?(modifier) }
        "#{modifier} #{tool}"
      end
    end
  end

  class Space < Base
    flexible :space

    fetches 'space', :planet, :moon, :galaxy, :nebula, :star_cluster, :constellation, :star, :agency, :agency_abv,
            :nasa_space_craft, :company, :meteorite, :launch_vehicle

    def self.distance_measurement = "#{rand(10..100)} #{fetch('space.distance_measurement')}"
  end

  class Tea < Base
    flexible :tea

    fetches 'tea', :type

    def self.variety(type: nil) = fetch("tea.variety.#{(type || self.type).downcase}")
  end

  class University < Base
    flexible :university

    GREEK_ALPHABET = %w[Α B Γ Δ E Z H Θ I K Λ M N Ξ O Π P Σ T Y Φ X Ψ Ω].freeze
    private_constant :GREEK_ALPHABET

    parses 'university', :name
    fetches 'university', :prefix, :suffix

    class << self
      def greek_organization = Array.new(3) { sample(greek_alphabet) }.join

      def greek_alphabet = GREEK_ALPHABET
    end
  end

  class Verb < Base
    fetches 'verbs', :base, :past, :past_participle, :simple_present, :ing_form
  end
end
