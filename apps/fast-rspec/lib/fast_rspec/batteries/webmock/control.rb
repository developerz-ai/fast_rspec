# frozen_string_literal: true

# WebMock's switches: what is on, what may reach the network, and what error messages show.
module WebMock
  def self.included(target)
    Deprecation.warning('include WebMock is deprecated. Please include WebMock::API instead')
    if target.method_defined?(:request)
      warn "WebMock#request was not included in #{target} to avoid name collision"
      return
    end

    target.define_method(:request) do |method, uri|
      Deprecation.warning('WebMock#request is deprecated. Please use WebMock::API#a_request method instead')
      WebMock.a_request(method, uri)
    end
  end

  include API
  extend API

  class << self
    alias request a_request

    def version = VERSION

    def enable!(options = {}) = HttpLibAdapters.switch(true, options[:except])

    def disable!(options = {}) = HttpLibAdapters.switch(false, options[:except])

    def allow_net_connect!(options = {})
      Config.instance.allow_net_connect = true
      Config.instance.net_http_connect_on_start = options[:net_http_connect_on_start]
    end
    alias enable_net_connect! allow_net_connect!

    # Replaces every earlier exception: a second call without `allow:` drops the first one's list.
    def disable_net_connect!(options = {})
      config = Config.instance
      config.allow_net_connect = false
      config.allow_localhost = options[:allow_localhost]
      config.allow = options[:allow]
      config.net_http_connect_on_start = options[:net_http_connect_on_start]
    end
    alias disallow_net_connect! disable_net_connect!

    def net_connect_allowed?(uri = nil)
      config = Config.instance
      return true if config.allow_net_connect
      return false if uri.nil?

      uri = Util::URI.normalize_uri(uri) if uri.is_a?(String)
      return true if config.allow_localhost && Util::URI.is_uri_localhost?(uri)

      net_connect_explicit_allowed?(config.allow, uri)
    end

    def net_http_connect_on_start?(uri)
      allowed = Config.instance.net_http_connect_on_start
      return allowed ? true : false if [true, false, nil].include?(allowed)

      net_connect_explicit_allowed?(allowed, uri)
    end

    def net_connect_explicit_allowed?(allowed, uri = nil)
      case allowed
      when Array then allowed.any? { |entry| net_connect_explicit_allowed?(entry, uri) }
      when Regexp then allowed.match?(uri.to_s) || allowed.match?(without_default_port(uri).to_s)
      when String
        allowed == uri.host || allowed == "#{uri.host}:#{uri.port}" || net_connect_allowed_url?(allowed, uri)
      else
        allowed.respond_to?(:call) && allowed.call(uri) ? true : false
      end
    end

    def show_body_diff! = Config.instance.show_body_diff = true
    def hide_body_diff! = Config.instance.show_body_diff = false
    def show_body_diff? = Config.instance.show_body_diff

    def show_stubbing_instructions! = Config.instance.show_stubbing_instructions = true
    def hide_stubbing_instructions! = Config.instance.show_stubbing_instructions = false
    def show_stubbing_instructions? = Config.instance.show_stubbing_instructions

    def reset!
      RequestRegistry.instance.reset!
      StubRegistry.instance.reset!
    end

    def reset_webmock
      Deprecation.warning('WebMock.reset_webmock is deprecated. Please use WebMock.reset! method instead')
      reset!
    end

    def reset_callbacks = CallbackRegistry.reset

    def after_request(options = {}, &block) = CallbackRegistry.add_callback(options, block)

    def registered_request?(request_signature) = StubRegistry.instance.registered_request?(request_signature)

    def globally_stub_request(order = :before_local_stubs, &)
      StubRegistry.instance.register_global_stub(order, &)
    end

    def print_executed_requests = puts(RequestExecutionVerifier.executed_requests_message)

    private

    # An entry without a path allows the whole origin; one with a path allows that path and query.
    def net_connect_allowed_url?(allowed, uri)
      return false unless allowed.match?(%r{\Ahttps?://}i)

      entry = Util::URI.parse(allowed)
      # A connection being opened has no path to compare yet.
      return false if uri.path.empty? && !entry.path.empty?

      wanted = Util::URI.normalize_uri(entry)
      actual = Util::URI.normalize_uri(Util::URI.parse(uri))
      return false unless wanted.origin == actual.origin

      (entry.path.empty? && entry.query.nil?) || (wanted.path == actual.path && wanted.query == actual.query)
    rescue Util::URI::InvalidURIError
      false
    end

    def without_default_port(uri) = uri.port == uri.default_port ? uri.omit(:port) : uri
  end

  %i[allow_net_connect! disable_net_connect! net_connect_allowed? reset_webmock reset_callbacks
     after_request registered_request?].each do |name|
    define_method(name) do |*args, &block|
      Deprecation.warning("WebMock##{name} instance method is deprecated. " \
                          "Please use WebMock.#{name} class method instead")
      WebMock.public_send(name, *args, &block)
    end
  end
end
