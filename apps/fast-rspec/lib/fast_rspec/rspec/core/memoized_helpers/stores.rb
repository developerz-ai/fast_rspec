# frozen_string_literal: true

module RSpec
  module Core
    module MemoizedHelpers
      # One value per name and example, even when several threads ask for it at once. Profilers
      # wrap `fetch_or_store` and look into `@memoized`, so both are named as in rspec.
      class ThreadsafeMemoized
        def initialize
          @memoized = {}
          @mutex = Support::ReentrantMutex.new
        end

        def fetch_or_store(key)
          @memoized.fetch(key) do
            @mutex.synchronize { @memoized.fetch(key) { @memoized[key] = yield } }
          end
        end
      end

      class NonThreadSafeMemoized
        def initialize
          @memoized = {}
        end

        def fetch_or_store(key)
          @memoized.fetch(key) { @memoized[key] = yield }
        end
      end

      # Takes the store's place during context hooks, where per-example state is meaningless.
      class ContextHookMemoized
        def self.isolate_for_context_hook(example_group_instance)
          store = self
          example_group_instance.instance_exec do
            @__memoized = store
            yield
          ensure
            __init_memoized
          end
        end

        def self.fetch_or_store(key, &)
          raise <<~MESSAGE
            #{key == :subject ? 'subject' : "let declaration `#{key}`"} accessed in #{article} #{hook_expression} hook at:
              #{CallerFilter.first_non_rspec_line}

            `let` and `subject` declarations are not intended to be called
            in #{article} #{hook_expression} hook, as they exist to define state that
            is reset between each example, while #{hook_expression} exists to
            #{hook_intention}.
          MESSAGE
        end

        class Before < self
          def self.article = 'a'
          def self.hook_expression = '`before(:context)`'
          def self.hook_intention = 'define state that is shared across examples in an example group'
        end

        class After < self
          def self.article = 'an'
          def self.hook_expression = '`after(:context)`'
          def self.hook_intention = 'cleanup state that is shared across examples in an example group'
        end
      end
    end
  end
end
