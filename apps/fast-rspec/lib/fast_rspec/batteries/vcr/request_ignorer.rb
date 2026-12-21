# frozen_string_literal: true

module VCR
  # Requests VCR lets through without recording or replaying them.
  class RequestIgnorer
    include Hooks

    define_hook :ignore_request

    LOCALHOST_ALIASES = %w[localhost 127.0.0.1 0.0.0.0 host.docker.internal].freeze

    def initialize
      @ignored_hosts = []
      # Parsing every URI is only worth it once there are hosts to compare with.
      ignore_request { |request| @ignored_hosts.any? && @ignored_hosts.include?(request.parsed_uri.host) }
    end

    def ignore_localhost=(value)
      value ? ignore_hosts(*LOCALHOST_ALIASES) : unignore_hosts(*LOCALHOST_ALIASES)
    end

    def localhost_ignored? = LOCALHOST_ALIASES.intersect?(@ignored_hosts)

    def ignore_hosts(*hosts)
      @ignored_hosts |= hosts
    end

    def unignore_hosts(*hosts)
      @ignored_hosts -= hosts
    end

    def ignore?(request) = invoke_hook(:ignore_request, request).any?
  end
end
