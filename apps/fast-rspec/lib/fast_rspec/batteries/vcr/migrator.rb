# frozen_string_literal: true

require 'yaml'

module VCR
  class Cassette
    # Rewrites VCR 1.x cassettes, which are dumped HTTPInteraction objects, in the current format.
    class Migrator
      def initialize(dir, out = $stdout)
        @dir = dir
        @out = out
      end

      def migrate!
        @out.puts "Migrating VCR cassettes in #{@dir}..."
        Dir["#{@dir}/**/*.yml"].each { |cassette| @out.puts "  - #{migrate_cassette(cassette)}" }
      end

      private

      def migrate_cassette(cassette)
        name = cassette.delete_prefix(@dir).delete_prefix('/')
        interactions = load_yaml(cassette)
        return "Ignored #{name} since it could not be parsed as YAML (does it have some ERB?)" unless interactions
        unless vcr_1_cassette?(interactions)
          return "Ignored #{name} since it does not appear to be a valid VCR 1.x cassette"
        end

        recorded_at = File.mtime(cassette)
        hashes = interactions.map { |interaction| migrate_interaction(interaction, recorded_at) }
        File.write(cassette, ::YAML.dump('http_interactions' => hashes, 'recorded_with' => "VCR #{VCR.version}"))
        "Migrated #{name}"
      end

      def load_yaml(cassette)
        ::YAML.unsafe_load_file(cassette)
      rescue ArgumentError, ::Psych::SyntaxError
        nil
      end

      def vcr_1_cassette?(content)
        content.is_a?(Array) && content.any? && content.all?(HTTPInteraction)
      end

      def migrate_interaction(interaction, recorded_at)
        interaction.recorded_at = recorded_at
        interaction.response.adapter_metadata = {}
        interaction.request.uri = without_standard_port(interaction.request.uri)
        [interaction.request, interaction.response].each do |message|
          message.headers = message.headers.to_h.transform_keys { |name| name.split('-').map(&:capitalize).join('-') }
          message.body ||= String.new(encoding: 'US-ASCII')
        end
        interaction.to_hash
      end

      def without_standard_port(uri)
        parsed = VCR.configuration.uri_parser.parse(uri)
        return uri unless [['http', 80], ['https', 443]].include?([parsed.scheme, parsed.port])

        parsed.port = nil
        parsed.to_s
      rescue ::URI::InvalidURIError
        uri
      end
    end
  end
end
