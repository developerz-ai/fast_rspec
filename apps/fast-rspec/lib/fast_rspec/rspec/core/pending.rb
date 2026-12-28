# frozen_string_literal: true

module RSpec
  module Core
    # `pending` and `skip`, called from inside an example or a `before` hook.
    module Pending
      NO_REASON_GIVEN = 'No reason given'
      NOT_YET_IMPLEMENTED = 'Not yet implemented'

      # Aborts the example that called `skip`.
      class SkipDeclaredInExample < StandardError
        attr_reader :argument

        # Where a hook skips after a failure, the report shows the class name as the message, as upstream's does.
        def initialize(argument)
          super()
          @argument = argument
        end
      end

      # A pending example passed, so it should no longer be pending. When Test::Unit is
      # loaded first its assertion error is the parent, for tools that look for that.
      class PendingExampleFixedError < (defined?(::Test::Unit::AssertionFailedError) ? ::Test::Unit::AssertionFailedError : StandardError) # rubocop:disable Layout/LineLength
      end

      def pending(message = nil, &)
        raise ArgumentError, Pending.block_given_message if block_given?

        example = RSpec.current_example
        unless example
          raise '`pending` may not be used outside of examples, such as in before(:context). Maybe you want `skip`?'
        end

        Pending.mark_pending!(example, message)
      end

      def skip(message = nil)
        example = RSpec.current_example
        Pending.mark_skipped!(example, message) if example

        raise SkipDeclaredInExample, message
      end

      class << self
        def mark_skipped!(example, message_or_bool)
          mark_pending!(example, message_or_bool)
          example.metadata[:skip] = true
        end

        def mark_pending!(example, message_or_bool)
          example.metadata[:pending] = true
          example.execution_result.pending_message = message_or_bool.is_a?(String) ? message_or_bool : NO_REASON_GIVEN
          example.execution_result.pending_fixed = false
        end

        def mark_fixed!(example)
          example.execution_result.pending_fixed = true
        end

        def block_given_message
          <<~MESSAGE
            The semantics of `RSpec::Core::Pending#pending` have changed in
            RSpec 3. In RSpec 2.x, it caused the example to be skipped. In
            RSpec 3, the rest of the example is still run but is expected to
            fail, and will be marked as a failure (rather than as pending) if
            the example passes.

            Passing a block within an example is now deprecated. Marking the
            example as pending provides the same behavior in RSpec 3 which was
            provided only by the block in RSpec 2.x.

            Move the code in the block provided to `pending` into the rest of
            the example body.

            Called from #{CallerFilter.first_non_rspec_line}.

          MESSAGE
        end
      end
    end
  end
end
