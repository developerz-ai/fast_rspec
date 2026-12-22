# frozen_string_literal: true

module Faker
  class Vehicle < Base
    flexible :vehicle

    MILEAGE_MIN = 10_000
    MILEAGE_MAX = 90_000
    VIN_KEYSPACE = %w[A B C D E F G H J K L M N P R S T U V W X Y Z 0 1 2 3 4 5 6 7 8 9].freeze
    VIN_TRANSLITERATION = {
      A: 1, B: 2, C: 3, D: 4, E: 5, F: 6, G: 7, H: 8, J: 1, K: 2, L: 3, M: 4, N: 5, P: 7, R: 9, S: 2, T: 3, U: 4, V: 5,
      W: 6, X: 7, Y: 8, Z: 9
    }.freeze
    VIN_WEIGHT = [8, 7, 6, 5, 4, 3, 2, 10, 0, 9, 8, 7, 6, 5, 4, 3, 2].freeze
    # Manufacturer codes of cars built in the United States.
    VIN_MANUFACTURERS = ['100'..'199', '400'..'499', '500'..'599', '700'..'799', '7A0'..'7F9'].map(&:to_a).freeze
    VIN_MODEL_YEARS = (VIN_KEYSPACE - %w[U Z 0]).freeze
    SG_CHECKSUM_WEIGHTS = [3, 14, 2, 12, 2, 11, 1].freeze
    SG_CHECKSUM_CHARS = 'AYUSPLJGDBZXTRMKHEC'
    private_constant :VIN_MANUFACTURERS, :VIN_MODEL_YEARS

    fetches_plural 'vehicle', :make, :style, :color, :transmission, :drive_type, :fuel_type, :car_type
    fetches 'vehicle', :manufacturer, :version

    class << self
      def vin
        manufacturer = sample(sample(VIN_MANUFACTURERS))
        descriptor = Array.new(5) { sample(VIN_KEYSPACE) }.join
        identifier = "#{sample(VIN_MODEL_YEARS)}#{sample(VIN_KEYSPACE)}#{rand(100_000..999_999)}"
        "#{manufacturer}#{descriptor}#{vin_check_digit("#{manufacturer}#{descriptor}0#{identifier}")}#{identifier}"
      end

      def model(make_of_model: '')
        fetch("vehicle.models_by_make.#{make_of_model.empty? ? make : make_of_model}")
      end

      def make_and_model
        make = self.make
        "#{make} #{model(make_of_model: make)}"
      end

      def engine = "#{doors} #{fetch('vehicle.cylinder_engine')}"

      def car_options = Array.new(rand(5...10)) { fetch('vehicle.car_options') }

      def standard_specs = Array.new(rand(5...10)) { fetch('vehicle.standard_specs') }

      def doors = sample(fetch_all('vehicle.doors'))

      def year = Time.backward(days: rand_in_range(365, 5475)).year

      def mileage(min: MILEAGE_MIN, max: MILEAGE_MAX) = rand_in_range(min, max)

      def license_plate(state_abbreviation: '')
        return plate('license_plate') if state_abbreviation.empty?

        plate("license_plate_by_state.#{state_abbreviation}")
      end

      def singapore_license_plate
        plate_number = plate('license_plate')
        "#{plate_number}#{singapore_checksum(plate_number)}"
      end

      alias manufacture manufacturer
      alias engine_size engine
      alias door_count doors
      alias kilometrage mileage

      private

      def plate(key) = regexify(bothify(fetch("vehicle.#{key}")))

      def vin_check_digit(vin)
        values = vin.each_char.map { |character| VIN_TRANSLITERATION.fetch(character.to_sym) { character.to_i } }
        remainder = Checksums.weighted_sum(values, VIN_WEIGHT) % 11
        remainder == 10 ? 'X' : remainder
      end

      # Letters count from A = 1, padded in front with "-"; digits are zero-padded. Some locales have
      # plates without letters.
      def singapore_checksum(plate_number)
        letters = plate_number[/^[A-Z]+/].to_s.rjust(3, '-').each_char.map { |letter| letter.ord - 64 }
        digits = Checksums.digits(plate_number[/\d+/].rjust(4, '0'))
        SG_CHECKSUM_CHARS[Checksums.weighted_sum(letters + digits, SG_CHECKSUM_WEIGHTS) % 19]
      end
    end
  end
end
