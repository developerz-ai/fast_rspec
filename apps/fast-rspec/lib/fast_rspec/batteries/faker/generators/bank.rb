# frozen_string_literal: true

module Faker
  class Bank < Base
    flexible :bank

    fetches 'bank', :name, :swift_bic

    class << self
      def account_number(digits: 10) = Array.new(digits) { rand(10) }.join

      def iban(country_code: 'GB')
        country_code ||= iban_country_code
        account = regexify(bban_pattern(country_code))
        "#{country_code.upcase}#{iban_checksum(country_code, account)}#{account}"
      end

      def iban_country_code = sample(translate('faker.bank.iban_details').keys).to_s.upcase

      def routing_number
        number = "#{ROUTING_PREFIXES.sample}#{Array.new(7) { kernel_digit }.join}"
        check = Checksums.weighted_sum(Checksums.digits(number[0, 8]), [7, 3, 9, 7, 3, 9, 7, 3]) % 10
        "#{number[0, 8]}#{check}"
      end

      def routing_number_with_format
        number = routing_number
        "#{(1..50).to_a.sample}-#{number[5, 4].to_i}/#{number[0, 5].to_i}"
      end

      def bsb_number
        state = (2..7).to_a.sample
        "#{BSB_BANKS.sample}#{state}#{Array.new(3) { kernel_digit }.join}"
      end

      private

      def iban_checksum(country_code, account)
        (98 - (Checksums.alphanumeric_value("#{account}#{country_code}00") % 97)).to_s.rjust(2, '0')
      end

      def bban_pattern(country_code)
        fetch("bank.iban_details.#{country_code.downcase}.bban_pattern")
      rescue FastRspec::Batteries::Faker::Translations.missing
        raise ArgumentError, "Could not find iban details for #{country_code}"
      end

      # US and Australian numbers ignore Faker::Config.random upstream. Drawing them from it
      # would shift every value a seeded test gets afterwards.
      def kernel_digit = (0..9).to_a.sample
    end

    ROUTING_PREFIXES = [*0..12, *21..32, *61..72, 80].map { |prefix| format('%02d', prefix) }.freeze
    BSB_BANKS = %w[01 03 06 08 11 12 73 76 78 30].freeze
    private_constant :ROUTING_PREFIXES, :BSB_BANKS
  end

  class Invoice < Base
    flexible :invoice

    class << self
      def amount_between(from: 0, to: 0) = rand_in_range(from, to).round(2)

      def creditor_reference(ref: '')
        ref = reference if ref.empty?
        "RF#{iban_checksum('RF', ref)}#{ref}"
      end

      # Fills the `#` run of the reference with a check digit, by the method the locale names.
      def reference(ref: '')
        pattern = fetch('invoice.reference.pattern')
        ref = regexify(pattern) if ref.empty?
        placeholder = ref[/#+/]
        return ref unless placeholder

        check_digit = __send__(fetch('invoice.reference.check_digit_method'), ref.delete('#'))
        ref.sub(placeholder, check_digit.to_s.rjust(placeholder.length, '0'))
      end

      private

      def iban_checksum(country_code, account)
        ((1 - Checksums.alphanumeric_value("#{account}#{country_code}00")) % 97).to_s.rjust(2, '0')
      end

      # The names below are `check_digit_method` values in the locale data.
      def method_731(base) = -cyclic_sum(base, [7, 3, 1]) % 10 # rubocop:disable Naming/VariableNumber

      def kidmod10(base) = -cyclic_sum(base, [1, 2]) % 10

      def cyclic_sum(base, weights)
        Checksums.digits(base).reverse.zip(weights.cycle).sum { |digit, weight| digit * weight }
      end
    end
  end
end
