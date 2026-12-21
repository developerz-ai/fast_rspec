# frozen_string_literal: true

module Faker
  class IdNumber < Base
    CHECKS = 'TRWAGMYFPDXBNJZSQVHLCKE'
    INVALID_SSN = [
      /0{3}-\d{2}-\d{4}/,
      /\d{3}-0{2}-\d{4}/,
      /\d{3}-\d{2}-0{4}/,
      /666-\d{2}-\d{4}/,
      /9\d{2}-\d{2}-\d{4}/
    ].freeze
    ZA_RACE_DIGIT = '8'
    ZA_CITIZENSHIP_DIGITS = %w[0 1].freeze
    BRAZILIAN_ID_FORMAT = /(\d{1,2})(\d{3})(\d{3})([\dX])/
    BRAZILIAN_ID_FROM = 10_000_000
    BRAZILIAN_ID_TO = 99_999_999
    CHILEAN_MODULO = 11

    parses 'id_number', :valid, :invalid

    class << self
      def ssn_valid
        area = rand(sample([1..665, 667..899]))
        format('%<area>03d-%<group>02d-%<serial>04d', area: area, group: rand(1..99), serial: rand(1..9999))
      end

      def spanish_citizen_number
        number = Number.number(digits: 8)
        "#{number}-#{CHECKS[number % 23]}"
      end

      def spanish_foreign_citizen_number
        number = Number.number(digits: 7)
        prefix = rand(3)
        "#{'XYZ'[prefix]}-#{number}-#{CHECKS["#{prefix}#{number}".to_i % 23]}"
      end

      def valid_south_african_id_number = south_african_number(Date.birthday.strftime('%y%m%d'))
      alias south_african_id_number valid_south_african_id_number

      # Its month and day of birth do not exist.
      def invalid_south_african_id_number
        year = Number.number(digits: 2)
        south_african_number("#{year}#{Number.between(from: 13, to: 99)}#{Number.between(from: 32, to: 99)}")
      end

      def brazilian_citizen_number(formatted: false)
        # One repeated digit passes the checksum but is not a valid number.
        digits = Number.leading_zero_number(digits: 9) until digits&.match?(/(\d)((?!\1)\d)+/)
        2.times { digits += brazilian_citizen_number_checksum_digit(digits) }
        formatted ? digits.sub(/(...)(...)(...)(..)/, '\1.\2.\3-\4') : digits
      end
      alias brazilian_cpf brazilian_citizen_number

      def brazilian_id(formatted: false)
        digits = Number.between(from: BRAZILIAN_ID_FROM, to: BRAZILIAN_ID_TO).to_s
        number = "#{digits}#{brazilian_id_checksum_digit(digits)}"
        formatted ? number.sub(BRAZILIAN_ID_FORMAT, '\1.\2.\3-\4') : number
      end
      alias brazilian_rg brazilian_id

      def chilean_id
        digits = Number.number(digits: 8)
        "#{digits}-#{chilean_verification_code(digits)}"
      end

      def croatian_id(international: false)
        digits = Number.number(digits: 10).to_s
        "#{'HR' if international}#{digits}#{croatian_id_checksum_digit(digits)}"
      end

      def danish_id_number(formatted: false, birthday: Faker::Date.birthday, gender: nil)
        control = sample(danish_control_digits(birthday))
        gender_digit = sample(danish_gender_digits(gender))
        "#{birthday.strftime('%d%m%y')}#{'-' if formatted}#{control}#{Number.number(digits: 2)}#{gender_digit}"
      end

      # Sex, year and month of birth, place of birth, order number and a mod 97 key.
      def french_insee_number
        birth = "#{sample([1, 2])}#{two_digits(0..99)}#{two_digits(1..12)}"
        number = "#{birth}#{Number.number(digits: 5)}#{Number.number(digits: 3)}"
        "#{number}#{(97 - (number.to_i % 97)).to_s.rjust(2, '0')}"
      end

      private

      def two_digits(range) = rand(range).to_s.rjust(2, '0')

      def south_african_number(birth_date)
        number = "#{birth_date}#{Number.number(digits: 4)}#{sample(ZA_CITIZENSHIP_DIGITS)}#{ZA_RACE_DIGIT}"
        "#{number}#{south_african_id_checksum_digit(number)}"
      end

      # The digits in even positions are doubled as one number, not one by one as in Luhn's.
      def south_african_id_checksum_digit(id_number)
        odd, even = Checksums.digits(id_number).partition.with_index { |_digit, index| index.even? }
        (-(odd.sum + (even.join.to_i * 2).digits.sum) % 10).to_s
      end

      def brazilian_citizen_number_checksum_digit(digits)
        brazilian_document_digit(brazilian_document_checksum(digits))
      end

      def brazilian_id_checksum_digit(digits)
        brazilian_document_digit(brazilian_document_checksum(digits), id: true)
      end

      def brazilian_document_checksum(digits)
        Checksums.weighted_sum(Checksums.digits(digits), (digits.size + 1).downto(2)) * 10
      end

      def brazilian_document_digit(checksum, id: false)
        remainder = checksum % 11
        id ? brazilian_id_digit(remainder) : brazilian_citizen_number_digit(remainder)
      end

      def brazilian_citizen_number_digit(remainder) = remainder == 10 ? '0' : remainder.to_s

      def brazilian_id_digit(remainder) = { 0 => '0', 1 => 'X' }.fetch(remainder) { (11 - remainder).to_s }

      def chilean_verification_code(digits)
        sum = Checksums.weighted_sum(Checksums.digits(digits), [3, 2, 7, 6, 5, 4, 3, 2])
        check = -sum % CHILEAN_MODULO
        check == 10 ? 'K' : check
      end

      # ISO 7064, MOD 11,10.
      def croatian_id_checksum_digit(digits)
        control = Checksums.digits(digits).inject(10) do |carry, digit|
          sum = (carry + digit) % 10
          (sum.zero? ? 10 : sum) * 2 % 11
        end
        (11 - control) % 10
      end

      # The first control digit encodes the century of birth.
      def danish_control_digits(birthday)
        case birthday.year
        when 1858..1899, 2037..2057 then [5, 6, 7, 8]
        when 1900..1936 then [0, 1, 2, 3]
        when 1937..1999 then [0, 1, 2, 3, 4, 9]
        when 2000..2036 then [4, 5, 6, 7, 8, 9]
        else
          raise ArgumentError, "Invalid birthday: #{birthday}. Danish CPR numbers are only distributed to " \
                               'persons born between 1858 and 2057.'
        end
      end

      def danish_gender_digits(gender)
        case gender.respond_to?(:to_sym) ? gender.to_sym : gender
        when nil then (0..9).to_a
        when :male then [1, 3, 5, 7, 9]
        when :female then [0, 2, 4, 6, 8]
        else
          raise ArgumentError, "Invalid gender #{gender}. Must be one of male, female, or be omitted."
        end
      end
    end
  end

  class SouthAfrica < Base
    class << self
      def id_number = IdNumber.south_african_id_number

      def valid_id_number = IdNumber.valid_south_african_id_number

      def invalid_id_number = IdNumber.invalid_south_african_id_number

      def phone_number = with_locale('en-ZA') { PhoneNumber.phone_number }

      def cell_phone = with_locale('en-ZA') { PhoneNumber.cell_phone }

      def pty_ltd_registration_number = Company.south_african_pty_ltd_registration_number

      def close_corporation_registration_number = Company.south_african_close_corporation_registration_number

      def listed_company_registration_number = Company.south_african_listed_company_registration_number

      def trust_registration_number = Company.south_african_trust_registration_number

      def vat_number = Finance.vat_number(country: 'ZA')
    end
  end
end
