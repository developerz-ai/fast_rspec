# frozen_string_literal: true

require 'uri'

module DatabaseCleaner
  # Refuses to clean what looks like a remote or a production database.
  class Safeguard
    HELP = 'Please refer to https://github.com/DatabaseCleaner/database_cleaner#safeguards'

    # An Exception as upstream has it: a suite's `rescue => e` must not swallow it.
    class Error < Exception # rubocop:disable Lint/InheritException
      class RemoteDatabaseUrl < Error
        def initialize = super("ENV['DATABASE_URL'] is set to a remote URL. #{HELP}")
      end

      class ProductionEnv < Error
        def initialize(env) = super("ENV['#{env}'] is set to production. #{HELP}")
      end

      class UrlNotAllowed < Error
        def initialize = super("ENV['DATABASE_URL'] is set to a URL that is not on the allowlist. #{HELP}")
      end
    end

    class RemoteDatabaseUrl
      LOCAL_HOSTS = %w[localhost 127.0.0.1].freeze

      def run
        url = ENV['DATABASE_URL'] # rubocop:disable Style/FetchEnvVar -- suites stub ENV with a plain Hash
        raise Error::RemoteDatabaseUrl if url && !allowed? && remote?(URI.parse(url))
      end

      private

      def remote?(uri)
        host = uri.host.to_s
        !(uri.scheme&.start_with?('sqlite') || host.empty? || LOCAL_HOSTS.include?(host) || host.end_with?('.local'))
      end

      def allowed?
        ENV['DATABASE_CLEANER_ALLOW_REMOTE_DATABASE_URL'] ||
          DatabaseCleaner.allow_remote_database_url || DatabaseCleaner.url_allowlist
      end
    end

    class Production
      KEYS = %w[ENV APP_ENV RACK_ENV RAILS_ENV].freeze

      def run
        key = KEYS.find { |name| ENV[name] == 'production' }
        raise Error::ProductionEnv, key if key && !allowed?
      end

      private

      def allowed?
        ENV['DATABASE_CLEANER_ALLOW_PRODUCTION'] ||
          DatabaseCleaner.allow_production
      end
    end

    class AllowedUrl
      def run
        allowlist = DatabaseCleaner.url_allowlist
        return unless allowlist

        # Entries are matched as `case` would: strings, patterns and procs all work.
        allowed = urls.any? { |url| allowlist.any? { |entry| entry === url } } # rubocop:disable Style/CaseEquality
        raise Error::UrlNotAllowed unless allowed
      end

      private

      # A worker's copy may be cleaned if the database that it was made from may: the list has the URL of that one.
      def urls
        original = FastRspec::Isolation::Databases.original('DATABASE_URL') if FastRspec::Runner.worker_id
        [ENV['DATABASE_URL'], *original] # rubocop:disable Style/FetchEnvVar
      end
    end

    CHECKS = [RemoteDatabaseUrl, Production, AllowedUrl].freeze

    def run = CHECKS.each { |check| check.new.run }
  end
end
