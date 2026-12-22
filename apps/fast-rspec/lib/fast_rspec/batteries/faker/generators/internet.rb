# frozen_string_literal: true

module Faker
  class Internet < Base
    PRIVATE_IPV4_ADDRESS_RANGES = [
      [10..10,   0..255,   0..255, 1..255], # 10.0.0.0/8, private networks
      [100..100, 64..127,  0..255, 1..255], # 100.64.0.0/10, carrier-grade NAT
      [127..127, 0..255,   0..255, 1..255], # 127.0.0.0/8, loopback
      [169..169, 254..254, 0..255, 1..255], # 169.254.0.0/16, link-local
      [172..172, 16..31,   0..255, 1..255], # 172.16.0.0/12, private networks
      [192..192, 0..0,     0..0,   1..255], # 192.0.0.0/24, IETF protocol assignments
      [192..192, 168..168, 0..255, 1..255], # 192.168.0.0/16, private networks
      [198..198, 18..19,   0..255, 1..255]  # 198.18.0.0/15, benchmarks between subnets
    ].each(&:freeze).freeze
    PRIVATE_NETS = [
      /^10\./, /^100\.(6[4-9]|[7-9]\d|1[0-1]\d|12[0-7])\./, /^127\./, /^169\.254\./, /^172\.(1[6-9]|2\d|3[0-1])\./,
      /^192\.0\.0\./, /^192\.168\./, /^198\.(1[8-9])\./
    ].freeze
    # "This" network, the documentation nets, 6to4 relays, multicast and future use.
    RESERVED_NETS = [
      /^0\./, /^192\.0\.2\./, /^192\.88\.99\./, /^198\.51\.100\./, /^203\.0\.113\./, /^(22[4-9]|23\d)\./,
      /^(24\d|25[0-5])\./
    ].freeze
    ALPHANUMERIC = [*'0'..'9', *'A'..'Z', *'a'..'z'].freeze
    INVALID_IN_EMAIL = %r{[^0-9A-Za-z!#$%&'*+\-/=?^_`\{|\}~.]}
    # How often `username` tries for a requested length before it settles for repeating or cutting.
    LENGTH_ATTEMPTS = 7
    private_constant :PRIVATE_NETS, :RESERVED_NETS, :ALPHANUMERIC, :INVALID_IN_EMAIL, :LENGTH_ATTEMPTS

    class << self
      def email(name: nil, separators: nil, domain: nil)
        local_part = separators ? username(specifier: name, separators: separators) : username(specifier: name)
        "#{local_part.gsub(INVALID_IN_EMAIL, '#')}@#{domain ? domain_name(domain: domain) : domain_name}"
      end

      # `specifier` is a name to build from, a minimum length or a range of lengths.
      def username(specifier: nil, separators: %w[. _])
        with_locale(:en) do
          case specifier
          when ::String
            names = shuffle(specifier.delete("'").scan(/[[:word:]]+/))
            next names.join(sample(separators)).downcase
          when Integer
            raise ArgumentError, 'Given argument is too large' if specifier > 10**6

            name = username_until(separators) { |candidate| candidate.length >= specifier }
            next name * ((specifier / name.length) + 1) if specifier.positive?
          when Range
            next username_until(separators, specifier.min) { |name| specifier.include?(name.length) }[0...specifier.max]
          end

          random_username(separators)
        end
      end
      alias user_name username

      def password(min_length: 8, max_length: 16, mix_case: true, special_characters: false)
        check_password_length(min_length, max_length, { mix_case: mix_case, special_characters: special_characters })

        length = rand(min_length..max_length)
        sets = [self::LLetters, ('0'..'9').to_a]
        sets << self::ULetters if mix_case
        sets << %w[! @ # $ % ^ & *] if special_characters
        password = sets.map { |set| sample(set) }
        characters = sets.flatten
        password << sample(characters) while password.length < length
        shuffle(password).join
      end

      def domain_name(subdomain: false, domain: nil)
        with_locale(:en) do
          parts = domain ? domain.split('.').map { |part| Char.prepare(part) } : [domain_word]
          parts << domain_suffix(safe: true) if parts.length < 2
          parts.unshift(Char.prepare(domain_word)) if subdomain && parts.length < 3
          parts.join('.')
        end
      end

      def fix_umlauts(string: '') = Char.fix_umlauts(string)

      def domain_word = with_locale(:en) { Char.prepare(Company.name.split.first) }

      def domain_suffix(safe: nil) = fetch(safe ? 'internet.safe_domain_suffix' : 'internet.domain_suffix')

      def mac_address(prefix: '')
        bytes = prefix.split(':').map(&:hex)
        bytes += Array.new(6 - bytes.size) { rand(256) }
        bytes.map { |byte| format('%02x', byte) }.join(':')
      end

      def ip_v4_address = Array.new(4) { rand_in_range(0, 255) }.join('.')

      def private_ip_v4_address = sample(PRIVATE_IPV4_ADDRESS_RANGES).map { |range| rand(range) }.join('.')

      def public_ip_v4_address
        loop do
          address = ip_v4_address
          return address unless reserved_net_checker[address]
        end
      end

      def private_nets_regex = PRIVATE_NETS

      def private_net_checker = ->(address) { PRIVATE_NETS.any? { |net| net.match?(address) } }

      def reserved_nets_regex = RESERVED_NETS

      def reserved_net_checker
        ->(address) { (PRIVATE_NETS + RESERVED_NETS).any? { |net| net.match?(address) } }
      end

      def ip_v4_cidr = "#{ip_v4_address}/#{rand(1..31)}"

      def ip_v6_address = Array.new(8) { rand(65_536).to_s(16) }.join(':')

      def ip_v6_cidr = "#{ip_v6_address}/#{rand(1..127)}"

      def url(host: domain_name, path: "/#{username}", scheme: 'http') = "#{scheme}://#{host}#{path}"

      def slug(words: nil, glue: nil)
        glue ||= sample(%w[- _])
        return words.delete(',.').gsub(' ', glue).downcase if words

        sample(translate('faker.internet.slug'), 2).join(glue)
      end

      def device_token = shuffle(rand(16**64).to_s(16).rjust(64, '0').chars).join

      def user_agent(vendor: nil) = agent('user_agent', vendor)

      def bot_user_agent(vendor: nil) = agent('bot_user_agent', vendor)

      # RFC 4122, version 4.
      def uuid
        parts = Config.random.bytes(16).unpack('NnnnnN')
        parts[2] = (parts[2] & 0x0fff) | 0x4000
        parts[3] = (parts[3] & 0x3fff) | 0x8000
        # Annotated tokens would need a hash per call.
        format('%08x-%04x-%04x-%04x-%04x%08x', *parts) # rubocop:disable Style/FormatStringToken
      end

      def base64(length: 16, padding: false, urlsafe: true)
        characters = ALPHANUMERIC + (urlsafe ? %w[- _] : %w[+ /])
        "#{Array.new(length) { sample(characters) }.join}#{'=' if padding}"
      end

      # A hash of the named generators' values.
      def user(*args)
        args = %w[username email] if args.empty?
        args.to_h { |name| [name.to_sym, __send__(name)] }
      end

      private

      def random_username(separators)
        first_name = Char.prepare(Name.first_name)
        full_name = [Name.first_name, Name.last_name].map { |name| Char.prepare(name) }
        sample([first_name, full_name.join(sample(separators))])
      end

      # Keeps the last attempt when none passes the block.
      def username_until(separators, specifier = nil)
        name = nil
        LENGTH_ATTEMPTS.times do
          name = username(specifier: specifier, separators: separators)
          break if yield name
        end
        name
      end

      def check_password_length(min_length, max_length, required)
        if min_length < 1 || max_length < 1
          raise ArgumentError, 'min_length and max_length must be greater than or equal to one'
        end
        raise ArgumentError, 'min_length must be smaller than or equal to max_length' if min_length > max_length

        types = required.select { |_type, wanted| wanted }.keys
        needed = types.sum { |type| type == :mix_case ? 2 : 1 }
        return if min_length >= needed

        raise ArgumentError, "min_length should be at least #{needed} to enable #{types.join(', ')} configuration"
      end

      def agent(kind, vendor)
        agents = translate("faker.internet.#{kind}")
        known = agents[vendor.to_sym] if vendor.respond_to?(:to_sym)
        sample(known || agents[sample(agents.keys)])
      end
    end

    class HTTP < Base
      STATUS_CODES = {
        information: [*100..103],
        successful: [*200..208, 226],
        redirect: [*300..308],
        client_error: [*400..418, *421..426, 428, 429, 431, 451],
        server_error: [*500..508, 510, 511]
      }.freeze
      STATUS_CODES_GROUPS = STATUS_CODES.keys.freeze

      # Ignores Faker::Config.random, as upstream: see Bank for why that stays.
      def self.status_code(group: nil)
        group ||= STATUS_CODES_GROUPS.sample
        STATUS_CODES.fetch(group) { raise ArgumentError, 'Invalid HTTP status code group' }.sample
      end
    end
  end
end
