# frozen_string_literal: true

require 'digest'

module Faker
  class Crypto < Base
    MD5_MIN_NUMBER_OF_CHARACTERS = 25
    SHA1_MIN_NUMBER_OF_CHARACTERS = 31
    SHA256_MIN_NUMBER_OF_CHARACTERS = 50
    SHA512_MIN_NUMBER_OF_CHARACTERS = 100

    class << self
      def md5 = Digest::MD5.hexdigest(Lorem.characters(number: MD5_MIN_NUMBER_OF_CHARACTERS))

      def sha1 = Digest::SHA1.hexdigest(Lorem.characters(number: SHA1_MIN_NUMBER_OF_CHARACTERS))

      def sha256 = Digest::SHA256.hexdigest(Lorem.characters(number: SHA256_MIN_NUMBER_OF_CHARACTERS))

      def sha512 = Digest::SHA512.hexdigest(Lorem.characters(number: SHA512_MIN_NUMBER_OF_CHARACTERS))
    end
  end
end
