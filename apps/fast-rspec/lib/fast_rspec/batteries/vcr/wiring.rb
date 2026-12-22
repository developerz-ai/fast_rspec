# frozen_string_literal: true

module FastRspec
  module Batteries
    module VCR
      # Zero-config VCR for suites that load it and leave it at that: cassettes where they already
      # are, requests hooked through WebMock, `vcr:` metadata in specs, and one set of cassettes per parallel test.
      module Wiring
        KEY = :vcr
        CASSETTE_DIRS = %w[
          spec/cassettes test/cassettes spec/vcr_cassettes test/vcr_cassettes spec/vcr test/vcr
          spec/fixtures/cassettes test/fixtures/cassettes spec/fixtures/vcr_cassettes test/fixtures/vcr_cassettes
          spec/fixtures/vcr test/fixtures/vcr fixtures/vcr_cassettes
        ].freeze
        private_constant :KEY, :CASSETTE_DIRS

        module_function

        # VCR refuses requests it has no cassette for, so a directory of that name is no reason to
        # load it.
        def applies? = loaded?

        def configured_by_user?
          return false unless loaded?

          !::VCR.configuration.cassette_library_dir.nil? || hooked?
        end

        # Call it after the test helpers loaded, configured or not: isolation is always wanted.
        def install!
          return unless applies?

          isolate_worker_threads
          # Without cassettes, hooking in would only refuse requests the suite makes today.
          directory = cassette_dir
          return if directory.nil? || configured_by_user?

          ::VCR.configure do |config|
            config.cassette_library_dir = directory
            config.hook_into :webmock
            config.configure_rspec_metadata! if defined?(::RSpec::Core)
          end
        end

        def cassette_dir = CASSETTE_DIRS.find { |dir| Dir.exist?(dir) }

        # Not an autoload that nothing has touched yet.
        def loaded? = Object.const_defined?(:VCR) && !Object.autoload?(:VCR)

        def hooked? = %i[WebMock Typhoeus Excon Faraday].any? { |hook| ::VCR::LibraryHooks.const_defined?(hook, false) }

        # Forked workers have a copy of everything; threads share it unless told otherwise.
        def isolate_worker_threads
          Runner::Hooks.on(:worker_boot, KEY) do
            ::VCR.isolate_thread! if loaded? && Thread.current != Thread.main
          end
        end

        private_class_method :cassette_dir, :loaded?, :hooked?, :isolate_worker_threads
      end
    end
  end
end
