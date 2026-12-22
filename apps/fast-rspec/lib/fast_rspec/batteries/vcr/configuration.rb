# frozen_string_literal: true

require 'uri'

module VCR
  class Configuration
    include Hooks
    include Logger::Mixin

    BUILT_IN_HOOKS = %i[webmock typhoeus excon faraday].freeze
    private_constant :BUILT_IN_HOOKS

    define_hook :before_record
    define_hook :before_playback
    define_hook :recompress_response
    define_hook :before_http_request
    define_hook :after_http_request, :prepend
    define_hook :preserve_exact_body_bytes
    define_hook :after_library_hooks_loaded

    attr_reader :default_cassette_options, :debug_logger, :logger
    attr_accessor :query_parser, :uri_parser
    attr_writer :allow_http_connections_when_no_cassette

    def initialize
      @allow_http_connections_when_no_cassette = nil
      @rspec_metadata_configured = false
      @default_cassette_options = {
        record: :once, record_on_error: true, match_requests_on: RequestMatcherRegistry::DEFAULT_MATCHERS,
        allow_unused_http_interactions: true, drop_unused_requests: false, serialize_with: :yaml,
        persist_with: :file_system, persister_options: {}
      }
      @uri_parser = ::URI
      # Name => values, whatever the order of the names.
      @query_parser = lambda do |query|
        ::URI.decode_www_form(query.to_s).group_by(&:first).transform_values { |pairs| pairs.map(&:last) }
      end
      self.debug_logger = nil
      register_built_in_hooks
    end

    def cassette_library_dir = VCR.cassette_persisters[:file_system].storage_location

    def cassette_library_dir=(dir)
      VCR.cassette_persisters[:file_system].storage_location = dir
    end

    def default_cassette_options=(overrides)
      @default_cassette_options.merge!(overrides)
    end

    def hook_into(*hooks)
      hooks.each { |hook| load_library_hook(hook) }
      invoke_hook(:after_library_hooks_loaded)
    end

    def ignore_hosts(*hosts) = VCR.request_ignorer.ignore_hosts(*hosts)
    alias ignore_host ignore_hosts

    def unignore_hosts(*hosts) = VCR.request_ignorer.unignore_hosts(*hosts)
    alias unignore_host unignore_hosts

    def ignore_localhost=(value)
      VCR.request_ignorer.ignore_localhost = value
    end

    def ignore_request(&) = VCR.request_ignorer.ignore_request(&)

    def allow_http_connections_when_no_cassette? = @allow_http_connections_when_no_cassette ? true : false

    def register_request_matcher(name, &) = VCR.request_matchers.register(name, &)

    def cassette_serializers = VCR.cassette_serializers

    def cassette_persisters = VCR.cassette_persisters

    # The placeholder is what the cassette holds; the block's value is what the code sees.
    def define_cassette_placeholder(placeholder, tag = nil, &block)
      before_record(tag) { |interaction| replace(interaction, call_block(block, interaction), placeholder, 'record') }
      before_playback(tag) do |interaction|
        replace(interaction, placeholder, call_block(block, interaction), 'playback')
      end
    end
    alias filter_sensitive_data define_cassette_placeholder

    def before_record(tag = nil, &) = super(tag_filter_from(tag), &)

    def before_playback(tag = nil, &) = super(tag_filter_from(tag), &)

    def after_http_request(*filters) = super(*filters.map { |filter| request_filter_from(filter) })

    # The hook runs in a fiber, which waits in `proceed` while the request is made.
    def around_http_request(*filters, &block)
      declaration = caller(1..1).first
      waiting = {}.compare_by_identity
      before_http_request(*filters) do |request|
        waiting[Thread.current] = fiber = around_hook_fiber(block)
        fiber.resume(Request::FiberAware.new(request))
      rescue StandardError
        waiting.delete(Thread.current)
        raise
      end
      after_http_request(->(_request) { waiting.key?(Thread.current) }) do |_request, response|
        finish_around_hook(waiting.delete(Thread.current), response, declaration)
      end
    end

    def configure_rspec_metadata!
      return if @rspec_metadata_configured

      VCR::RSpec::Metadata.configure!
      @rspec_metadata_configured = true
    end

    def debug_logger=(stream)
      @debug_logger = stream
      @logger = stream ? Logger.new(stream) : Logger::Null
    end

    def preserve_exact_body_bytes_for?(http_message)
      invoke_hook(:preserve_exact_body_bytes, http_message, VCR.current_cassette).any?
    end

    private

    def load_library_hook(hook)
      return require("fast_rspec/batteries/vcr/library_hooks/#{hook}") if BUILT_IN_HOOKS.include?(hook.to_sym)

      # Other gems bring hooks under upstream's path.
      file = "vcr/library_hooks/#{hook}"
      begin
        require file
      rescue LoadError => e
        raise unless e.path == file

        raise ArgumentError, "#{hook.inspect} is not a supported VCR HTTP library hook."
      end
    end

    def replace(interaction, text, replacement, phase)
      log { "before_#{phase}: replacing #{text.inspect} with #{replacement.inspect}" }
      interaction.filter!(text, replacement)
    end

    def around_hook_fiber(block)
      thread = Thread.current
      Fiber.new do |request|
        # JRuby's fibers are threads of their own.
        VCR.link_context(thread, Fiber.current) if RUBY_ENGINE == 'jruby'
        block.call(request)
      ensure
        VCR.unlink_context(Fiber.current) if RUBY_ENGINE == 'jruby'
      end
    end

    def finish_around_hook(fiber, response, declaration)
      fiber.resume(response)
    rescue FiberError => e
      raise Errors::AroundHTTPRequestHookError,
            "Your around_http_request hook declared at #{declaration} must call #proceed on the yielded " \
            "request but did not. (actual error: #{e.class}: #{e.message})"
    end

    def tag_filter_from(tag)
      tag ? ->(_, cassette) { cassette.tags.include?(tag) } : -> { true }
    end

    def request_filter_from(filter) = filter.is_a?(Symbol) ? ->(request) { request.public_send(filter) } : filter

    def register_built_in_hooks
      recompress_response(tag_filter_from(:recompress_response)) do |interaction|
        interaction.response.recompress if interaction.response.vcr_decompressed?
      end
      before_playback(:update_content_length_header) do |interaction|
        interaction.response.update_content_length_header
      end
      before_record(:decode_compressed_response) do |interaction|
        interaction.response.decompress if interaction.response.compressed?
      end
      preserve_exact_body_bytes { |_, cassette| cassette&.tags&.include?(:preserve_exact_body_bytes) }
    end

    def log_prefix = '[VCR::Configuration] '
  end
end
