# frozen_string_literal: true

require_relative 'percent'
require_relative 'uri_joining'
require_relative 'uri_variations'

module WebMock
  module Util
    autoload :Punycode, 'fast_rspec/batteries/webmock/util/punycode'

    # The URI of a request or stub. Lenient where the stdlib's is strict (spaces, brackets and
    # non-ASCII characters are what people write in stubs), and comparable by meaning: default
    # ports, dot segments, letter case and percent-encoding do not make two URIs different.
    #
    # Reads like Addressable::URI, which is what upstream hands to user callbacks.
    class URI
      include URIJoining

      class InvalidURIError < StandardError; end

      # RFC 3986, appendix B.
      PARTS = %r{\A(?:([^:/?#]+):)?(?://([^/?#]*))?([^?#]*)(?:\?([^#]*))?(?:#(.*))?\z}m
      AUTHORITY = /\A(?:([^\[\]]*)@)?(.*?)(?::([^:@\[\]]*))?\z/m
      DEFAULT_PORTS = { 'http' => 80, 'https' => 443, 'ftp' => 21, 'ssh' => 22 }.freeze
      COMPONENTS = %i[scheme user password host port path query fragment].freeze

      UNSAFE_IN_PATH = /[^a-zA-Z0-9\-._~!$&'()*+,;=:@%]/n
      UNSAFE_IN_QUERY = %r{[^a-zA-Z0-9\-._~!$'()*+,=:@/?%]}n
      UNSAFE_IN_FRAGMENT = %r{[^a-zA-Z0-9\-._~!$&'()*+,;=:@/?%]}n
      UNSAFE_IN_HOST = /[^a-zA-Z0-9\-._~!$&'()*+,;=:\[\]]/n
      UNSAFE_IN_USERINFO = /[^a-zA-Z0-9\-._~!$&'()*+,;=:]/n

      REMEMBERED = 500

      extend URIVariations

      @lock = Mutex.new
      @normalized = {}

      class << self
        def parse(uri)
          return uri.dup if uri.is_a?(self)

          scheme, authority, path, query, fragment = uri.to_s.match(PARTS).captures
          new(scheme:, path:, query:, fragment:, **split_authority(authority))
        end

        def join(*uris) = uris.map { |uri| parse(uri) }.reduce(:join)

        # Ours as it is, with what it remembers; anything else parsed.
        def wrap(uri) = uri.is_a?(self) ? uri : parse(uri)

        # Parses what people type: "www.example.com/a b", "localhost:3000", "http:///host".
        def heuristic_parse(uri)
          return uri.dup if uri.is_a?(self)

          text = uri.to_s.strip
          text = "http://#{text}" unless text.match?(%r{\A[a-z][a-z0-9+.-]*:/}i)
          text = text.sub(%r{\A(https?):/+}i, '\1://') unless text.match?(%r{\Ahttps?://[^/]}i)
          text = text.sub(%r{(?<=://)[^/?#]+}) { |authority| authority.gsub(' ', '%20') } if text.include?(' ')
          parse(text)
        end

        # A URL is typically seen several times: in the stub, each request and each assertion.
        def normalize_uri(uri)
          return uri if uri.is_a?(Regexp)
          return normalize_parts(uri) unless uri.is_a?(String)

          key = [-uri, Config.instance.query_values_notation]
          known = @lock.synchronize { @normalized[key] }
          return known.dup if known

          normalize_parts(uri).tap { |normalized| remember(key, normalized.dup) }
        end

        def sort_query_values(values)
          sorted = values.sort do |(key, value), (other_key, other_value)|
            by_key = key <=> other_key
            by_key.zero? ? compare_values(value, other_value) : by_key
          end
          values.is_a?(Hash) ? sorted.to_h : sorted
        end

        def strip_default_port_from_uri_string(uri_string)
          uri_string.sub(%r{\A(http://[^/?#]+):80(?=[/?#]|\z)}, '\1')
                    .sub(%r{\A(https://[^/?#]+):443(?=[/?#]|\z)}, '\1')
        end

        def encode_unsafe_chars_in_userinfo(userinfo) = Percent.encode(userinfo, UNSAFE_IN_USERINFO)

        def is_uri_localhost?(uri) = uri.respond_to?(:host) && LOCALHOSTS.include?(uri.host)

        private

        # A name alone comes before the same name with a value.
        def compare_values(value, other)
          return (value.nil? ? 0 : 1) <=> (other.nil? ? 0 : 1) if value.nil? || other.nil?

          (value <=> other) || 0
        end

        def remember(key, normalized)
          normalized.normalized_string
          @lock.synchronize do
            @normalized.clear if @normalized.size >= REMEMBERED
            @normalized[key] = normalized
          end
        end

        def normalize_parts(uri)
          uri = "http://#{uri}" if uri.is_a?(String) && !uri.match?(%r{^https?://}i)
          normalized = heuristic_parse(uri)
          normalized.query = canonical_query(normalized.query) if normalized.query
          normalized = normalized.normalize
          # A literal "+" and a space both arrive as "+" in some clients, but not in others.
          normalized.query = normalized.query.gsub('+', '%2B') if normalized.query
          normalized.settle
        end

        def split_authority(authority)
          return {} unless authority

          userinfo, host, port = authority.match(AUTHORITY).captures
          user, password = userinfo&.strip&.split(':', 2)
          user ||= '' if userinfo
          { user:, password:, host:, port: port == '' ? nil : port }
        end

        def canonical_query(query)
          notation = Config.instance.query_values_notation
          values = QueryMapper.query_to_values(query, notation:)
          QueryMapper.values_to_query(sort_query_values(values), notation:)
        end
      end

      LOCALHOSTS = %w[localhost 127.0.0.1 0.0.0.0 [::1]].freeze

      attr_reader(*COMPONENTS)

      def initialize(components = {})
        @scheme, @user, @password, @host, @path, @query, @fragment =
          components.values_at(:scheme, :user, :password, :host, :path, :query, :fragment)
        @port = port_number(components[:port])
        @path ||= ''
        @path = "/#{@path}" if @host && !@path.empty? && !@path.start_with?('/')
        validate!
      end

      # As Addressable's: a copy's components are its own, so changing one in place leaves the
      # original, and the copies remembered by normalize_uri, as they were. One by one, as every request
      # takes some copies, and going through a list takes eight times as long.
      def initialize_copy(source)
        super
        @scheme = @scheme.dup
        @user = @user.dup
        @password = @password.dup
        @host = @host.dup
        @path = @path.dup
        @query = @query.dup
        @fragment = @fragment.dup
      end

      COMPONENTS.each do |name|
        variable = :"@#{name}"
        define_method(:"#{name}=") do |value|
          instance_variable_set(variable, name == :port ? port_number(value) : value)
          @path ||= ''
          forget_derived
        end
      end

      def userinfo = @user && (@password ? "#{@user}:#{@password}" : @user)

      def authority
        return unless @host

        "#{"#{userinfo}@" if @user}#{@host}#{":#{@port}" if @port}"
      end

      # The host as a socket wants it, without the brackets of an IPv6 literal.
      def hostname = @host&.delete_prefix('[')&.delete_suffix(']')

      def default_port = @scheme && DEFAULT_PORTS[@scheme.downcase]

      def inferred_port = @port || default_port

      def origin = "#{@scheme}://#{@host}#{":#{@port}" if @port && @port != default_port}"

      def site = "#{"#{@scheme}:" if @scheme}#{"//#{authority}" if @host}"

      def request_uri = "#{@path.empty? ? '/' : @path}#{"?#{@query}" if @query}"

      def query_values(return_type = Hash)
        return if @query.nil?

        pairs = @query.split('&').reject(&:empty?).map do |pair|
          name, value = pair.split('=', 2)
          [Percent.decode(name.tr('+', ' ')), value && Percent.decode(value.tr('+', ' '))]
        end
        return_type == Hash ? pairs.to_h : pairs
      end

      def query_values=(values)
        self.query = values && ::URI.encode_www_form(values)
      end

      def to_s
        "#{site}#{@path}#{"?#{@query}" if @query}#{"##{@fragment}" if @fragment}".force_encoding(Encoding::UTF_8)
      end
      alias to_str to_s

      def to_hash = COMPONENTS.to_h { |name| [name, public_send(name)] }

      def omit(*components)
        dup.tap { |copy| components.each { |name| copy.public_send(:"#{name}=", nil) } }
      end

      def userinfo=(value)
        self.user, self.password = value&.split(':', 2)
      end

      def absolute? = !@scheme.nil?
      def relative? = @scheme.nil?

      def normalize
        port = @port unless @port == default_port
        self.class.new(scheme: @scheme&.downcase, user: normalized_credential(@user),
                       password: normalized_credential(@password), host: normalized_host, port:,
                       path: normalized_path, query: normalized_query,
                       fragment: normalized_fragment)
      end

      def normalized_path
        segments = @path.strip.split('/', -1).map { |segment| Percent.normalize(segment, UNSAFE_IN_PATH) }
        path = remove_dot_segments(segments)
        path.empty? && @host ? '/' : path
      end

      def path_without_dot_segments = remove_dot_segments(@path.split('/', -1))

      def normalized_host
        host = @host&.strip&.downcase
        return host if host.nil? || host.match?(/\A[a-z0-9\-.]*[a-z0-9]\z/)

        host = Percent.decode(host)
        host = Punycode.host_to_ascii(host) if !host.ascii_only? && host.valid_encoding?
        Percent.encode(host.sub(/(?<=[^.])\.\z/, ''), UNSAFE_IN_HOST)
      end

      def ==(other)
        uri?(other) && normalized_string == normalized_string_of(other)
      end

      def ===(other)
        normalized_string == normalized_string_of(other)
      rescue InvalidURIError
        false
      end

      def eql?(other) = other.is_a?(self.class) && to_s == other.to_s
      def hash = to_s.hash
      def inspect = "#<#{self.class} URI:#{self}>"

      def freeze
        normalized_string
        super
      end

      # Every request is compared with many stubs, so what the comparisons need is worked out once.
      def normalized_string = @normalized_string ||= normalize.to_s

      # The same without the query, for stubs that check parameters themselves. A fragment may have a "?", too.
      def normalized_resource = @normalized_resource ||= normalized_string.sub(/\A([^?#]*)\?[^#]*/, '\1')

      def variations = @variations ||= self.class.variations_of_uri_as_strings(self)

      # For a URI that is normalized already: notes that, and spells out the default port.
      def settle
        settled = to_s
        self.port ||= default_port
        @normalized_string = settled
        self
      end

      private

      def forget_derived
        @normalized_string = @normalized_resource = @variations = nil
      end

      def port_number(value)
        value.is_a?(String) ? Integer(value, 10) : value
      rescue ArgumentError
        raise InvalidURIError, "Invalid port number: #{value.inspect}"
      end

      def validate!
        raise InvalidURIError, "Absolute URI missing hierarchical segment: '#{self}'" if hostless?
        return if @host.nil? || (!@host.match?(%r{[<>{}/\\?#@"[[:space:]]]}) && well_formed_literal?)

        raise InvalidURIError, "Invalid character in host: '#{@host}'"
      end

      def hostless? = @scheme&.match?(/\Ahttps?\z/i) && (@host.nil? || @host.empty?) && @path.empty?

      # Brackets and colons only make sense as an IP literal: [::1], [v1.x].
      def well_formed_literal?
        !@host.match?(/[\[\]:]/) || @host.match?(/\A\[[^\[\]]+\]\z/)
      end

      def uri?(other)
        other.is_a?(self.class) || (other.respond_to?(:to_str) && other.respond_to?(:scheme))
      end

      def normalized_string_of(other)
        other.is_a?(self.class) ? other.normalized_string : self.class.parse(other).normalized_string
      end

      def normalized_credential(value)
        value && Percent.normalize(value.strip, Percent::UNSAFE_OR_PERCENT)
      end

      # "&", ";" and "+" separate or stand for something in a query, so their encoded forms are
      # not the same as the bare characters; "=" only in a name.
      def normalized_query
        return if @query.nil? || @query.empty?

        @query.split('&', -1).map do |pair|
          name, equals, value = pair.partition('=')
          "#{Percent.normalize(name, UNSAFE_IN_QUERY, '&;+%=')}#{equals}" \
            "#{Percent.normalize(value, UNSAFE_IN_QUERY, '&;+%')}"
        end.join('&')
      end

      def normalized_fragment
        Percent.normalize(@fragment, UNSAFE_IN_FRAGMENT) unless @fragment.nil? || @fragment.empty?
      end

      def remove_dot_segments(segments)
        return segments.join('/') unless segments.include?('.') || segments.include?('..')

        last = segments.size - 1
        kept = segments.each_with_index.with_object([]) do |(segment, index), output|
          output.pop if segment == '..' && output.size > 1
          if !['.', '..'].include?(segment) then output << segment
          elsif index == last then output << ''
          end
        end
        kept.join('/')
      end
    end
  end
end
