# frozen_string_literal: true

require 'delegate'
require 'uri'

module VCR
  # rubocop:disable-next Lint/StructNewOverride -- `method` answers both, see below
  class Request < Struct.new(:method, :uri, :body, :headers)
    include Normalizers::Header
    include Normalizers::Body

    STANDARD_PORTS = [['http', 80], ['https', 443]].freeze
    OBJECT_METHOD = Object.instance_method(:method)
    private_constant :STANDARD_PORTS, :OBJECT_METHOD

    def self.from_hash(hash)
      new(hash['method']&.to_sym, hash['uri'], body_from(hash['body']), hash['headers'], :skip_port_stripping)
    end

    def initialize(*args)
      as_recorded = args.last == :skip_port_stripping
      super(*(as_recorded ? args[0...-1] : args))
      self.method = method.to_s.downcase.to_sym if method
      self.uri = without_standard_port(uri) unless as_recorded
    end

    def to_hash
      { 'method' => method.to_s, 'uri' => uri, 'body' => serializable_body, 'headers' => headers }
    end

    def parsed_uri = VCR.configuration.uri_parser.parse(uri)

    # The HTTP method, but still Object#method when asked for one.
    def method(*args) = args.empty? ? super : OBJECT_METHOD.bind_call(self, *args)

    # A request together with what VCR is going to do with it.
    class Typed < DelegateClass(self)
      attr_reader :type

      def initialize(request, type)
        @type = type
        super(request)
      end

      def ignored? = type == :ignored
      def stubbed_by_vcr? = type == :stubbed_by_vcr
      def externally_stubbed? = type == :externally_stubbed
      def recordable? = type == :recordable
      def unhandled? = type == :unhandled

      # Whether it reaches the network.
      def real? = ignored? || recordable?
      def stubbed? = stubbed_by_vcr? || externally_stubbed?

      undef method
    end

    # What `around_http_request` yields.
    class FiberAware < DelegateClass(Typed)
      def proceed = Fiber.yield

      def to_proc = proc { proceed }

      undef method
    end

    private

    def without_standard_port(uri)
      return if uri.nil?

      parsed = parsed_uri
      return uri unless STANDARD_PORTS.include?([parsed.scheme, parsed.port])

      parsed.port = nil
      parsed.to_s
    end
  end
end
