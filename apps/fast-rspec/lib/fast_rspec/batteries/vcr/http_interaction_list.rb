# frozen_string_literal: true

module VCR
  class Cassette
    # Recorded interactions, each played back once unless repeats are allowed. What it cannot
    # answer goes to the list of the cassette around it.
    class HTTPInteractionList
      include Logger::Mixin

      module NullList
        module_function

        def response_for(*) = nil
        def has_interaction_matching?(*) = false
        def has_used_interaction_matching?(*) = false
        def remaining_unused_interaction_count(*) = 0
      end

      attr_reader :interactions, :request_matchers, :allow_playback_repeats, :parent_list

      def initialize(interactions, request_matchers, allow_playback_repeats = false, # rubocop:disable Style/OptionalBooleanParameter -- upstream's signature
                     parent_list = NullList, log_prefix = '')
        @interactions = interactions.dup
        @request_matchers = request_matchers
        @allow_playback_repeats = allow_playback_repeats
        @parent_list = parent_list
        @log_prefix = log_prefix
        @used_interactions = []
        @keys = {}.compare_by_identity
        @mutex = Mutex.new
        log(1) { "Initialized HTTPInteractionList with #{description}" }
      end

      def response_for(request)
        @mutex.synchronize do
          if (index = @interactions.index(&matching(request)))
            use(index, request).response
          elsif @allow_playback_repeats && (interaction = @used_interactions.find(&matching(request)))
            interaction.response
          else
            @parent_list.response_for(request)
          end
        end
      end

      def has_interaction_matching?(request)
        @interactions.any?(&matching(request)) ||
          (@allow_playback_repeats && has_used_interaction_matching?(request)) ||
          @parent_list.has_interaction_matching?(request)
      end

      def has_used_interaction_matching?(request) = @used_interactions.any?(&matching(request))

      def remaining_unused_interaction_count = @interactions.size

      def assert_no_unused_interactions!
        return if @interactions.empty?

        logger = Logger.new(nil)
        unused = @interactions.map do |interaction|
          "  - #{logger.request_summary(interaction.request, @request_matchers)} => " \
            "#{logger.response_summary(interaction.response)}"
        end
        raise Errors::UnusedHTTPInteractionError,
              "There are unused HTTP interactions left in the cassette:\n#{unused.join("\n")}"
      end

      private

      attr_reader :log_prefix

      def use(index, request)
        interaction = @interactions.delete_at(index)
        @used_interactions.unshift(interaction)
        log(1) do
          "Found matching interaction for #{summary(request)} at index #{index}: " \
            "#{response_summary(interaction.response)}"
        end
        interaction
      end

      # The property a built-in matcher compares is worked out once per request, and once per
      # recorded interaction, when it is first looked at.
      def matching(request)
        matchers = @request_matchers.map { |name| VCR.request_matchers[name] }
        return ->(interaction) { matches_with_log?(request, interaction, matchers) } if logging?
        unless matchers.all?(&:key)
          return ->(interaction) { matchers.all? { |matcher| matcher.matches?(request, interaction.request) } }
        end

        wanted = nil
        lambda do |interaction|
          wanted ||= matchers.map { |matcher| matcher.key.call(request) }
          wanted == (@keys[interaction] ||= matchers.map { |matcher| matcher.key.call(interaction.request) })
        end
      end

      def matches_with_log?(request, interaction, matchers)
        recorded = interaction.request
        log(1) { "Checking if #{summary(request)} matches #{summary(recorded)} using #{@request_matchers.inspect}" }
        matchers.zip(@request_matchers).all? do |matcher, name|
          matched = matcher.matches?(request, recorded)
          log(2) do
            "#{name} (#{matched ? 'matched' : 'did not match'}): current request #{summary(request)} " \
              "vs #{summary(recorded)}"
          end
          matched
        end
      end

      def summary(request) = request_summary(request, @request_matchers)

      def description
        contents = @interactions.map { |one| "#{summary(one.request)} => #{response_summary(one.response)}" }
        "request matchers #{@request_matchers.inspect} and #{@interactions.size} interaction(s): " \
          "{ #{contents.join(', ')} }"
      end
    end
  end
end
