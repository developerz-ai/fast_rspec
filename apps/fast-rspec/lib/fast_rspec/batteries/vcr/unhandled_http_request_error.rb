# frozen_string_literal: true

module VCR
  module Errors
    # A request without a recording, made while recording is not allowed. The message lists the
    # ways out that fit the cassettes in use.
    class UnhandledHTTPRequestError < Error
      RULE = '=' * 80
      DOCS = 'https://benoittgt.github.io/vcr/?v=%s#/%s'
      private_constant :RULE, :DOCS

      # Lines of advice, and the documentation page to go with them.
      ALL_SUGGESTIONS = {
        use_new_episodes: [
          ['You can use the :new_episodes record mode to allow VCR to',
           'record this new request to the existing cassette'], 'record_modes/new_episodes'
        ],
        delete_cassette_for_once: [
          ['The current record mode (:once) does not allow new requests to be recorded',
           'to a previously recorded cassette. You can delete the cassette file and re-run',
           'your tests to allow the cassette to be recorded with this request'], 'record_modes/once'
        ],
        deal_with_none: [
          ['The current record mode (:none) does not allow requests to be recorded. You',
           'can temporarily change the record mode to :once, delete the cassette file ',
           'and re-run your tests to allow the cassette to be recorded with this request'], 'record_modes/none'
        ],
        none_without_file: [
          ['The current record mode (:none) does not allow requests to be recorded.',
           'One or more cassette names registered was not found. Use ',
           ':new_episodes or :once record modes to record a new cassette'], 'record_modes/none'
        ],
        use_a_cassette: [
          ['If you want VCR to record this request and play it back during future test',
           'runs, you should wrap your test (or this portion of your test) in a',
           '`VCR.use_cassette` block'], 'getting_started'
        ],
        allow_http_connections_when_no_cassette: [
          ['If you only want VCR to handle requests made while a cassette is in use,',
           'configure `allow_http_connections_when_no_cassette = true`. VCR will',
           'ignore this request since it is made when there is no cassette'],
          'configuration/allow_http_connections_when_no_cassette'
        ],
        ignore_request: [
          ['If you want VCR to ignore this request (and others like it), you can',
           'set an `ignore_request` callback'], 'configuration/ignore_request'
        ],
        allow_playback_repeats: [
          ['The cassette contains an HTTP interaction that matches this request,',
           'but it has already been played back. If you wish to allow a single HTTP',
           'interaction to be played back multiple times, set the `:allow_playback_repeats`',
           'cassette option'], 'request_matching/playback_repeats'
        ],
        match_requests_on: [
          ['The cassette contains %s not been',
           'played back. If your request is non-deterministic, you may need to',
           'change your :match_requests_on cassette option to be more lenient',
           'or use a custom request matcher to allow it to match'], 'request_matching'
        ],
        try_debug_logger: [
          ["If you're surprised VCR is raising this error",
           'and want insight about how VCR attempted to handle the request,',
           'you can use the debug_logger configuration option to log more details'], 'configuration/debug_logging'
        ]
      }.freeze

      attr_reader :request

      def initialize(request)
        @request = request
        @cassettes = VCR.cassettes.to_a.reverse
        super(construct_message)
      end

      private

      def construct_message
        ['', '', RULE, 'An HTTP request has been made that VCR does not know how to handle:',
         request_description, '', situation, '', suggestions, RULE, '', ''].join("\n")
      end

      def request_description
        lines = ["  #{request.method.to_s.upcase} #{request.uri}"]
        lines << "  Headers:\n#{headers}" if matchers.include?(:headers)
        lines << "  Body: #{request.body}" if matchers.include?(:body)
        lines.join("\n")
      end

      def matchers
        return VCR.configuration.default_cassette_options[:match_requests_on] if @cassettes.empty?

        @cassettes.flat_map(&:match_requests_on)
      end

      def headers
        request.headers.flat_map { |name, values| values.map { |value| "    #{name}: #{value.inspect}" } }.join("\n")
      end

      def situation
        if @cassettes.empty?
          return "There is currently no cassette in use. There are a few ways\n" \
                 'you can configure VCR to handle this request:'
        end

        "#{cassettes_in_use}\n\n" \
          "Under the current configuration VCR can not find a suitable HTTP interaction\n" \
          "to replay and is prevented from recording new requests. There are a few ways\n" \
          'you can deal with this:'
      end

      def cassettes_in_use
        intro = if @cassettes.one? then 'VCR is currently using the following cassette:'
                else 'VCR are currently using the following cassettes:'
                end
        details = @cassettes.map do |cassette|
          "  - #{cassette.file}\n    " \
            "- :record => #{cassette.record_mode.inspect}\n    " \
            "- :match_requests_on => #{cassette.match_requests_on.inspect}"
        end
        [intro, *details].join("\n")
      end

      # Numbered bullet points, then the page each number stands for.
      def suggestions
        chosen = suggestion_keys.map { |key| ALL_SUGGESTIONS.fetch(key) }
        points = chosen.each_with_index.map { |(lines, _), index| "  * #{lines.join("\n    ")} [#{index + 1}]." }
        notes = chosen.each_with_index.map do |(_, page), index|
          "[#{index + 1}] #{format(DOCS, VCR.version.gsub(/\W/, '-'), page)}"
        end
        "#{points.join("\n").sub('%s', remaining_interactions)}\n\n#{notes.join("\n")}"
      end

      def suggestion_keys
        if @cassettes.empty?
          return %i[try_debug_logger use_a_cassette allow_http_connections_when_no_cassette ignore_request]
        end

        keys = %i[try_debug_logger use_new_episodes ignore_request]
        keys.push(*record_mode_suggestion)
        keys << :allow_playback_repeats if @cassettes.any? { |one| already_played?(one) }
        keys << :match_requests_on if remaining_count.positive?
        keys
      end

      def record_mode_suggestion
        case @cassettes.map(&:record_mode).uniq
        when [:none]
          recorded = @cassettes.all? { |cassette| File.exist?(cassette.file) }
          recorded ? :deal_with_none : :none_without_file
        when [:once] then :delete_cassette_for_once
        end
      end

      def already_played?(cassette) = cassette.http_interactions.has_used_interaction_matching?(request)

      def remaining_count
        @remaining_count ||= @cassettes.sum { |one| one.http_interactions.remaining_unused_interaction_count }
      end

      def remaining_interactions
        remaining_count == 1 ? '1 HTTP interaction that has' : "#{remaining_count} HTTP interactions that have"
      end
    end
  end
end
