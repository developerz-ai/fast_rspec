# frozen_string_literal: true

module Faker
  # Bitcoin's Base58: the bytes as one big-endian number, a `1` for each leading zero byte.
  module Base58
    ALPHABET = '123456789ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz'
    private_constant :ALPHABET

    def self.encode(str)
      bytes = str.bytes
      number = bytes.inject(0) { |value, byte| (value << 8) | byte }
      encoded = number.zero? ? '' : number.digits(58).reverse.map { |digit| ALPHABET[digit] }.join
      ('1' * bytes.take_while(&:zero?).size) + encoded
    end
  end
end
