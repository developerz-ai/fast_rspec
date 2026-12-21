# frozen_string_literal: true

require_relative 'action_cable/have_broadcasted_to'
require_relative 'action_cable/have_streams'

module RSpec
  module Rails
    module Matchers
      extend RSpec::Matchers::DSL

      # expect { … }.to have_broadcasted_to('chat_1').with(text: 'Hi')
      def have_broadcasted_to(target = nil)
        check_action_cable_adapter
        ActionCable::HaveBroadcastedTo.new(target, channel: described_class)
      end

      alias_matcher(:broadcast_to, :have_broadcasted_to) { |words| words.sub('have broadcasted', 'broadcast') }

      private

      def check_action_cable_adapter
        return if ::ActionCable.server.pubsub.is_a?(::ActionCable::SubscriptionAdapter::Test)

        raise StandardError, 'To use ActionCable matchers set `adapter: test` in your cable.yml'
      end
    end
  end
end
