# frozen_string_literal: true

module RSpec
  module Rails
    # `type: :channel`: Rails' channel and connection test cases.
    module ChannelExampleGroup
      # Always there, whichever frameworks the app loads: gems reopen it.
      module ClassMethods
      end

      if FeatureCheck.has_action_cable_testing?
        extend ActiveSupport::Concern
        include RailsExampleGroup
        include ::ActionCable::Connection::TestCase::Behavior
        include ::ActionCable::Channel::TestCase::Behavior

        module ClassMethods
          def channel_class
            _described(_channel_class, ::ActionCable::Channel::Base, 'channel', 'tests MyChannelClass')
          end

          def connection_class
            return super if !_connection_class && respond_to?(:tests_connection) && channel_spec?

            _described(_connection_class, ::ActionCable::Connection::Base, 'connection', 'tests MyConnectionClass')
          end

          private

          def channel_spec?
            klass = _channel_class || described_class
            klass.is_a?(Class) && klass <= ::ActionCable::Channel::Base
          end

          def _described(explicit, base, kind, hint)
            klass = explicit || described_class
            return klass if klass.is_a?(Class) && klass <= base

            raise "Described class is not a #{kind} class.\n" \
                  "Specify the #{kind} class in the `describe` statement or set it manually using `#{hint}`"
          end
        end

        def have_rejected_connection
          raise_error(::ActionCable::Connection::Authorization::UnauthorizedError)
        end

        # Negated only: "no stream at all".
        def have_streams
          check_subscribed!
          Matchers::ActionCable::HaveStream.new
        end

        def have_stream_from(stream)
          check_subscribed!
          Matchers::ActionCable::HaveStream.new(stream)
        end

        def have_stream_for(object) = have_stream_from(broadcasting_for(object))
      end
    end
  end
end
