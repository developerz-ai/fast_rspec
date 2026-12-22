# frozen_string_literal: true

module Faker
  class Travel
    class Airport < Base
      class << self
        def name(size:, region:) = fetch("airport.#{region}.#{size}")

        def iata(size:, region:) = fetch("airport.#{region}.iata_code.#{size}")
      end
    end

    class TrainStation < Base
      REGIONS = %w[germany spain united_kingdom united_states].freeze
      TYPES = %w[metro railway].freeze
      private_constant :REGIONS, :TYPES

      class << self
        def name(region: nil, type: nil)
          validate_argument(region, REGIONS, 'region') unless type
          validate_argument(type, TYPES, 'type') unless region
          region ||= sample(REGIONS)
          type ||= sample(TYPES)
          fetch("train_station.#{region}.#{type}")
        end

        private

        def validate_argument(argument, allowed, name)
          return if argument.nil? || allowed.include?(argument)

          raise ArgumentError, "'#{argument}' not found, #{name} can be blank, or one of the following, " \
                               "as strings: #{allowed.join(', ')}"
        end
      end
    end
  end
end
