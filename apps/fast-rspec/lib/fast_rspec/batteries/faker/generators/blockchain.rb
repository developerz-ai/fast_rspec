# frozen_string_literal: true

require 'digest'

module Faker
  class Blockchain
    # Base58Check: a double SHA-256 of the payload supplies the four check bytes.
    def self.base58_check(payload)
      Base58.encode(payload + Digest::SHA256.digest(Digest::SHA256.digest(payload))[0, 4])
    end
    private_class_method :base58_check

    class Aeternity < Base
      ALPHABET = [*'0'..'9', *'a'..'z', *'A'..'Z'].freeze
      private_constant :ALPHABET

      class << self
        def address = "ak_#{rand_strings}"

        def transaction = "th_#{rand_strings(51)}"

        def contract = "ct_#{rand_strings}"

        def oracle = "ok_#{rand_strings(51)}"

        private

        def rand_strings(length = 50) = Array.new(length) { sample(shuffle(ALPHABET)) }.join
      end
    end

    class Bitcoin < Base
      PROTOCOL_VERSIONS = { main: 0, testnet: 111 }.freeze

      class << self
        def address = address_for(:main)

        def testnet_address = address_for(:testnet)

        private

        def address_for(network)
          version = PROTOCOL_VERSIONS.fetch(network)
          Blockchain.__send__(:base58_check, [version].pack('C') + Config.random.bytes(20))
        end
      end
    end

    class Ethereum < Base
      HEX = [*'0'..'9', *'a'..'f'].freeze
      private_constant :HEX

      def self.address = "0x#{Array.new(40) { sample(shuffle(HEX)) }.join}"
    end

    class Tezos < Base
      PREFIXES = {
        tz1: [6, 161, 159],
        KT1: [2, 90, 121],
        edpk: [13, 15, 37, 217],
        edsk: [13, 15, 58, 7],
        edsig: [9, 245, 205, 134, 18],
        B: [1, 52],
        o: [5, 116]
      }.freeze

      class << self
        def account = encode_tz(:tz1, 20)

        def contract = encode_tz(:KT1, 20)

        def operation = encode_tz(:o, 32)

        def block = encode_tz(:B, 32)

        def signature = encode_tz(:edsig, 64)

        def public_key = encode_tz(:edpk, 32)

        def secret_key = encode_tz(:edsk, 32)

        private

        def encode_tz(prefix, payload_size)
          payload = PREFIXES.fetch(prefix).pack('C*') + Config.random.bytes(payload_size)
          Blockchain.__send__(:base58_check, payload)
        end
      end
    end
  end
end
