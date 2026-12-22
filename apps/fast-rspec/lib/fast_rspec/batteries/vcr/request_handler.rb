# frozen_string_literal: true

module VCR
  # Decides what happens to one request. Each library hook subclasses it with `vcr_request` and
  # an `on_<type>_request` for what the decision means to its library.
  class RequestHandler
    include Logger::Mixin

    def handle
      log { "Handling request: #{summary} (disabled: #{disabled?})" }
      invoke_before_request_hook
      type = request_type(consume_stub: true)
      log { "Identified request type (#{type}) for #{summary}" }
      set_typed_request_for_after_hook(type)
      send(:"on_#{type}_request")
    end

    private

    def set_typed_request_for_after_hook(type) # rubocop:disable Naming/AccessorMethodName -- upstream's extension point
      @after_hook_typed_request = Request::Typed.new(vcr_request, type)
    end

    def request_type(consume_stub: false)
      if externally_stubbed? then :externally_stubbed
      elsif should_ignore? then :ignored
      elsif has_response_stub?(consume_stub) then :stubbed_by_vcr
      elsif VCR.real_http_connections_allowed? then :recordable
      else :unhandled
      end
    end

    def invoke_before_request_hook
      return if disabled? || !VCR.configuration.has_hooks_for?(:before_http_request)

      VCR.configuration.invoke_hook(:before_http_request, Request::Typed.new(vcr_request, request_type))
    end

    def invoke_after_request_hook(vcr_response)
      return if disabled?

      VCR.configuration.invoke_hook(:after_http_request, @after_hook_typed_request, vcr_response)
    end

    def externally_stubbed? = false

    def should_ignore? = disabled? || VCR.request_ignorer.ignore?(vcr_request)

    def disabled? = VCR.library_hooks.disabled?(library_name)

    # Asking for the response uses it up, so only the final decision may.
    def has_response_stub?(consume_stub)
      consume_stub ? stubbed_response : VCR.http_interactions.has_interaction_matching?(vcr_request)
    end

    def stubbed_response = @stubbed_response ||= VCR.http_interactions.response_for(vcr_request)

    # VCR::LibraryHooks::WebMock::RequestHandler => :webmock
    def library_name = @library_name ||= self.class.name.split('::')[-2].downcase.to_sym

    def on_externally_stubbed_request; end
    def on_ignored_request; end
    def on_stubbed_by_vcr_request; end
    def on_recordable_request; end

    def on_unhandled_request
      raise Errors::UnhandledHTTPRequestError.new(vcr_request) # rubocop:disable Style/RaiseArgs -- it takes a request, not a message
    end

    def summary
      matchers = VCR.current_cassette&.match_requests_on ||
                 VCR.configuration.default_cassette_options[:match_requests_on]
      request_summary(vcr_request, matchers)
    end

    def log_prefix = "[#{library_name}] "
  end
end
