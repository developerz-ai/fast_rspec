# frozen_string_literal: true

module RSpec
  module Rails
    module Matchers
      module ActionCable
        # Counts the messages a block broadcasts to one stream.
        class HaveBroadcastedTo < BaseMatcher
          include Counting

          def initialize(target, channel:)
            super()
            @target = target
            @channel = channel
            exactly(1)
          end

          # The block gets each message that matches, for expectations on it.
          def with(data = nil, &block)
            @data = data.is_a?(Hash) ? data.with_indifferent_access : data
            @block = block if block
            self
          end

          # The channel the stream of a model belongs to, where the spec does not describe it.
          def from_channel(channel)
            @channel = channel
            self
          end

          def matches?(block)
            unless block.is_a?(Proc)
              raise ArgumentError, 'have_broadcasted_to and broadcast_to only support block expectations'
            end

            earlier = messages.size
            block.call
            found, @others = messages.drop(earlier).partition { |message| matching_message?(message) }
            @found_count = found.size
            expected_count?(@found_count)
          end

          def description = "have broadcasted #{expectation}"

          def failure_message
            others = @others.map { |message| "\n   #{message}" }
            listing = "\nBroadcasted messages to #{stream}:#{others.join}" if others.any?
            "expected to broadcast #{expectation}, but broadcast #{@found_count}#{listing}"
          end

          def failure_message_when_negated
            "expected not to broadcast #{expectation('any')}, but broadcast #{@found_count}"
          end

          def supports_block_expectations? = true

          private

          def messages = ::ActionCable.server.pubsub.broadcasts(stream)

          def matching_message?(message)
            message = ActiveSupport::JSON.decode(message)
            message = message.with_indifferent_access if message.is_a?(Hash)
            return false unless @data.nil? || values_match?(@data, message)

            @block&.call(message)
            true
          end

          def stream
            @stream ||= @target.is_a?(String) || @target.is_a?(Symbol) ? @target.to_s : stream_of_channel
          end

          def stream_of_channel
            return @channel.broadcasting_for(@target) if @channel.respond_to?(:channel_name)

            raise ArgumentError, "Broadcasting channel can't be inferred. Please, specify it with `from_channel`"
          end

          def expectation(count = "#{message_expectation_modifier} #{@expected_number}")
            messages = "#{count} messages to #{stream}"
            return messages if @data.nil?

            "#{messages} with #{@data.is_a?(RSpec::Matchers::Composable) ? @data.description : @data.inspect}"
          end
        end
      end
    end
  end
end
