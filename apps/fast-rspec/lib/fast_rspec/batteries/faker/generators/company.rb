# frozen_string_literal: true

module Faker
  class Company < Base
    flexible :company

    SPANISH_TYPES = %w[A B C D E F G H J N P Q R S U V W].freeze
    # Types whose control character is a digit; the others take a letter.
    SPANISH_DIGIT_TYPES = %w[A B C D E F G H J U V].freeze
    BRAZILIAN_WEIGHTS = [6, 5, 4, 3, 2, 9, 8, 7, 6, 5, 4, 3, 2].freeze
    REGON_WEIGHTS = { 9 => [8, 9, 2, 3, 4, 5, 6, 7], 14 => [2, 4, 8, 5, 0, 9, 7, 3, 6, 1, 2, 4, 8] }.freeze
    INN_WEIGHTS = [3, 7, 2, 4, 10, 3, 5, 9, 4, 6, 8].freeze
    GST_DIGITS = [*'0'..'9', *'A'..'Z'].freeze
    GST_STATES = ('02'..'38')
    private_constant :SPANISH_TYPES, :SPANISH_DIGIT_TYPES, :BRAZILIAN_WEIGHTS, :REGON_WEIGHTS, :INN_WEIGHTS,
                     :GST_DIGITS, :GST_STATES

    parses 'company', :name
    fetches 'company', :suffix, :industry, :type, :profession, :department, :sic_code

    class << self
      def catch_phrase = one_of_each('buzzwords')

      def buzzword = sample(translate('faker.company.buzzwords').flatten)

      def bs = one_of_each('bs')

      def logo = "https://pigment.github.io/fake-logos/logos/medium/color/#{rand(1..13)}.png"

      def ein = random_digits(9).insert(2, '-')

      def duns_number = random_digits(9).insert(5, '-').insert(2, '-')

      def spanish_organisation_number(organization_type: nil)
        organization_type = sample(SPANISH_TYPES) unless SPANISH_TYPES.include?(organization_type)
        code = random_digits(7)
        "#{organization_type}#{code}#{spanish_cif_control_digit(organization_type, code)}"
      end

      def swedish_organisation_number
        base = "#{sample([1, 2, 3, 5, 6, 7, 8, 9])}#{sample((0..9).to_a)}#{sample((2..9).to_a)}#{random_digits(6)}"
        "#{base}#{luhn_algorithm(base)}"
      end

      def czech_organisation_number
        base = Array.new(7) { sample((0..9).to_a) }
        "#{base.join}#{(11 - (Checksums.weighted_sum(base, 8.downto(2)) % 11)) % 10}"
      end

      def french_siren_number
        base = Array.new(8) { rand(10) }.join
        "#{base}#{luhn_algorithm(base)}"
      end

      def french_siret_number
        location = rand(100).to_s.rjust(4, '0')
        number = "#{french_siren_number}#{location}"
        "#{number}#{luhn_algorithm(number)}"
      end

      def norwegian_organisation_number
        loop do
          base = "#{sample([8, 9])}#{random_digits(7)}"
          check = mod11(base)
          return "#{base}#{check}" if check
        end
      end

      def australian_business_number
        base = random_digits(9)
        "#{99 - (abn_checksum("00#{base}") % 89)}#{base}"
      end

      def polish_taxpayer_identification_number
        loop do
          digits = Array.new(3) { rand(1..9) } + Array.new(7) { rand(10) }
          return digits.join if Checksums.weighted_sum(digits, [6, 5, 7, 2, 3, 4, 5, 6, 7]) % 11 == digits.last
        end
      end

      def polish_register_of_national_economy(length: 9)
        weights = REGON_WEIGHTS.fetch(length) { raise ArgumentError, 'Length should be 9 or 14' }
        loop do
          digits = Array.new(length) { rand(10) }
          return digits.join if Checksums.weighted_sum(digits, weights) % 11 % 10 == digits.last
        end
      end

      def south_african_pty_ltd_registration_number = "#{four_digits}/#{south_african_serial}/07"

      def south_african_close_corporation_registration_number
        prefix = sample(%i[ck year]) == :ck ? "CK#{rand(10..99)}" : four_digits
        "#{prefix}/#{south_african_serial}/23"
      end

      def south_african_listed_company_registration_number = "#{four_digits}/#{south_african_serial}/06"

      def south_african_trust_registration_number = "IT#{rand(10..9999)}/#{rand(10..9_999_999_999)}"

      def brazilian_company_number(formatted: false)
        digits = Array.new(8) { Number.digit } + [0, 0, 0, Number.non_zero_digit]
        2.times { digits << brazilian_check_digit(digits) }
        number = digits.join
        formatted ? number.sub(/(..)(...)(...)(....)(..)/, '\1.\2.\3/\4-\5') : number
      end

      def russian_tax_number(region: nil, type: :legal)
        region ||= format('%02d', rand(1..92))
        return with_inn_digit("#{region}#{rand(1_000_000..9_999_999)}", 9) if type == :legal

        with_inn_digit(with_inn_digit("#{region}#{rand(10_000_000..99_999_999)}", 10), 11)
      end

      def indian_gst_number(state_code: nil)
        unless state_code.nil? || GST_STATES.include?(state_code) || state_code == '98'
          raise ArgumentError, 'state code must be in a range of 02 to 38 or 98'
        end

        state_code ||= sample(sample([GST_STATES.to_a, ['98']]))
        base = "#{state_code}#{indian_taxpayer_number}#{rand(0..9)}"
        "#{base}Z#{gst_check_character(base)}"
      end

      private

      def one_of_each(key) = translate("faker.company.#{key}").map { |words| sample(words) }.join(' ')

      def random_digits(count) = rand(10**count).to_s.rjust(count, '0')

      def four_digits = rand(1000..9999)

      def south_african_serial = rand(1000..9_999_999_999)

      def luhn_algorithm(number) = Checksums.luhn(number)

      def abn_checksum(abn)
        Checksums.weighted_sum(Checksums.digits(abn), [10, 1, 3, 5, 7, 9, 11, 13, 15, 17, 19])
      end

      # Nil when the check digit would need two digits.
      def mod11(number)
        weights = [2, 3, 4, 5, 6, 7].cycle
        check = -Checksums.digits(number).reverse.sum { |digit| digit * weights.next } % 11
        check unless check == 10
      end

      def spanish_cif_control_digit(organization_type, code)
        control = Checksums.digits(code).each_with_index.sum do |digit, index|
          index.odd? ? digit : spanish_b_algorithm(digit)
        end
        control = -control % 10
        SPANISH_DIGIT_TYPES.include?(organization_type) ? control : 'JABCDEFGHI'[control]
      end

      def spanish_b_algorithm(value) = (value.to_i * 2).digits.sum

      def brazilian_check_digit(digits)
        remainder = Checksums.weighted_sum(digits, BRAZILIAN_WEIGHTS.last(digits.size)) % 11
        remainder < 2 ? 0 : 11 - remainder
      end

      def with_inn_digit(number, length)
        sum = Checksums.weighted_sum(Checksums.digits(number), INN_WEIGHTS.last(length))
        "#{number}#{sum % 11 % 10}"
      end

      # Three letters, the holder type, a letter, up to four digits and a letter.
      def indian_taxpayer_number
        name = Array.new(3) { sample(self::ULetters) }.join
        holder = sample(%w[A B C F G H L J P T K])
        "#{name}#{holder}#{sample(self::ULetters)}#{rand(0..9999)}#{sample(self::ULetters)}"
      end

      # Luhn's algorithm in base 36.
      def gst_check_character(base)
        sum = base.each_char.with_index.sum do |character, index|
          (GST_DIGITS.index(character) * (index.odd? ? 2 : 1)).divmod(36).sum
        end
        GST_DIGITS[-sum % 36]
      end
    end
  end
end
