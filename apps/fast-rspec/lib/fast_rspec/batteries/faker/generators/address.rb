# frozen_string_literal: true

module Faker
  class Address < Base
    flexible :address

    parses 'address', :street_name, :community, :full_address
    fetches 'address', :time_zone, :street_suffix, :city_suffix, :city_prefix, :state_abbr, :state, :country,
            :country_code, :country_code_long

    class << self
      def city(options: {}) = parse(options[:with_state] ? 'address.city_with_state' : 'address.city')

      def street_address(include_secondary: false)
        street = parse('address.street_address')
        numerify(include_secondary ? "#{street} #{secondary_address}" : street)
      end

      def secondary_address = bothify(fetch('address.secondary_address'))

      def building_number = bothify(fetch('address.building_number'))

      def mail_box = bothify(fetch('address.mail_box'))

      def zip_code(state_abbreviation: '')
        return bothify(fetch("address.postcode_by_state.#{state_abbreviation}")) unless state_abbreviation.empty?

        numerify(letterify(fetch('address.postcode')), leading_zero: true)
      end
      alias zip zip_code
      alias postcode zip_code

      def country_by_code(code: 'US') = fetch("address.country_by_code.#{code}")

      def country_name_to_code(name: 'united_states') = fetch("address.country_by_name.#{name}")

      def latitude = (rand * 180) - 90

      def longitude = (rand * 360) - 180

      # The named parts of an address; a keyword passes options to the part of that name.
      def full_address_as_hash(*attrs, **attrs_params)
        options = attrs_params.transform_keys(&:to_sym)
        attrs.map(&:to_sym).to_h { |attr| [attr, public_send(attr, **options.fetch(attr, {}))] }
      end
    end
  end
end
