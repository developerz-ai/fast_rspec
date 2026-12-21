# frozen_string_literal: true

module Faker
  class Barcode < Base
    class << self
      def ean(length = 8) = generate_barcode("ean_#{Integer(length)}")

      def upc_a = generate_barcode('upc_a')

      def upc_e = generate_barcode('upc_e')

      def isbn = generate_barcode('isbn')

      def ismn = generate_barcode('ismn')

      def issn = generate_barcode('issn')

      def ean_with_composite_symbology(length = 8) = "#{ean(length)}|#{composite_symbol}"

      def upc_a_with_composite_symbology = "#{upc_a}|#{composite_symbol}"

      def upc_e_with_composite_symbology = "#{upc_e}|#{composite_symbol}"

      private

      def composite_symbol = bothify(parse('barcode.composite_symbol'))

      def generate_barcode(kind)
        barcode = parse("barcode.#{kind}")
        "#{barcode}#{generate_check_digit(*sum_even_odd(barcode))}"
      end

      # Digit sums of the odd and the even positions, counted from the right.
      def sum_even_odd(number)
        number.to_i.digits.partition.with_index { |_digit, index| index.even? }.map(&:sum)
      end

      def generate_check_digit(odd_sum, even_sum) = -((odd_sum * 3) + even_sum) % 10
    end
  end

  class ChileRut < Base
    @last_rut = nil

    class << self
      attr_reader :last_rut

      def rut(min_rut: 1, max_rut: 99_999_999, fixed: false)
        @last_rut = fixed ? min_rut : rand_in_range(min_rut, max_rut)
      end

      # The verification digit of the last `rut`.
      def dv
        weights = [2, 3, 4, 5, 6, 7].cycle
        remainder = Checksums.digits(last_rut).reverse.sum { |digit| digit * weights.next } % 11
        { 0 => '0', 1 => 'k' }.fetch(remainder) { (11 - remainder).to_s }
      end

      def check_digit = dv

      def full_rut(min_rut: 1, max_rut: 99_999_999, fixed: false, formatted: false)
        number = rut(min_rut: min_rut, max_rut: max_rut, fixed: fixed)
        number = number.to_s.gsub(/(?<=\d)(?=(\d{3})+\z)/, '.') if formatted
        "#{number}-#{dv}"
      end
    end
  end

  class Code < Base
    flexible :code

    # Reporting body identifiers, the first two digits of an IMEI.
    RBI = %w[01 10 30 33 35 44 45 49 50 51 52 53 54 86 91 98 99].freeze
    private_constant :RBI

    fetches 'code', :asin

    class << self
      def npi = rand(10**10).to_s.rjust(10, '0')

      def isbn(base: 10)
        case base
        when 10 then isbn10
        when 13 then isbn13
        else raise ArgumentError, 'base must be 10 or 13'
        end
      end

      def ean(base: 13)
        raise ArgumentError, 'base must be 8 or 13' unless [8, 13].include?(base)

        number = digits(base - 1)
        "#{number}#{Checksums.gs1(number)}"
      end

      def rut
        value = Number.number(digits: 8)
        remainder = Checksums.weighted_sum(Checksums.digits(value), [3, 2, 7, 6, 5, 4, 3, 2]) % 11
        "#{value}-#{{ 0 => '0', 1 => 'k' }.fetch(remainder) { 11 - remainder }}"
      end

      # Singapore: the century's letter, the year, a serial number and a check letter.
      def nric(min_age: 18, max_age: 65)
        year = Date.birthday(min_age: min_age, max_age: max_age).year
        prefix = year < 2000 ? 'S' : 'T'
        number = "#{year.to_s[-2..]}#{digits(5)}"
        "#{prefix}#{number}#{generate_nric_check_alphabet(number, prefix)}"
      end

      def imei
        number = "#{sample(RBI)}#{Array.new(12) { rand(0..9) }.join}"
        "#{number}#{Checksums.luhn(number)}"
      end

      # Canada: 0 and 8 are not provinces.
      def sin
        number = "#{sample([1, 2, 3, 4, 5, 6, 7, 9])}#{Array.new(7) { rand(0..9) }.join}"
        "#{number}#{Checksums.luhn(number)}"
      end

      private

      def digits(count) = rand((10**(count - 1))..((10**count) - 1))

      def isbn10
        number = digits(9)
        check = Checksums.weighted_sum(Checksums.digits(number), 1..9) % 11
        "#{number}-#{check == 10 ? 'X' : check}"
      end

      def isbn13
        number = digits(12)
        "#{number}-#{Checksums.gs1(number)}"
      end

      def generate_nric_check_alphabet(values, prefix)
        total = Checksums.weighted_sum(Checksums.digits(values), [2, 7, 6, 5, 4, 3, 2])
        total += 4 if prefix == 'T'
        'ABCDEFGHIZJ'[10 - (total % 11)]
      end
    end
  end

  class NationalHealthService < Base
    class << self
      def british_number
        number = rand(999_000_001...999_999_999)
        number -= 1 if check_digit(number: number) == 10
        "#{number}#{check_digit(number: number)}".sub(/(\d{3})(\d{3})/, '\1 \2 ')
      end

      private

      def check_digit(number: 0) = -Checksums.weighted_sum(Checksums.digits(number), 10.downto(2)) % 11
    end
  end

  class VulnerabilityIdentifier < Base
    def self.cve(year: ::Time.now.year) = "CVE-#{year}-#{rand_in_range(1, 99_999).to_s.rjust(4, '0')}"
  end
end
