# frozen_string_literal: true

module RSpec
  module Matchers
    module DSL
      # What can be declared inside a `define` block.
      module Macros
        RAISE_NOTIFIER = ->(failure, _opts) { raise failure }
        private_constant :RAISE_NOTIFIER

        def match(options = {}, &)
          define_match(:matches?, options, &)
        end

        def match_when_negated(options = {}, &)
          define_match(:does_not_match?, options, &)
        end

        def match_unless_raises(expected_exception = Exception, &match_block)
          define_user_override(:matches?, match_block) do |actual|
            @actual = actual
            super(*actual_arg_for(match_block))
            true
          rescue expected_exception => e
            @rescued_exception = e
            false
          end
        end

        def failure_message(&definition)
          define_user_override(__method__, definition)
        end

        def failure_message_when_negated(&definition)
          define_user_override(__method__, definition)
        end

        def description(&definition)
          define_user_override(__method__, definition)
        end

        def diffable
          define_method(:diffable?) { true }
        end

        def supports_block_expectations
          define_method(:supports_block_expectations?) { true }
        end

        def chain(method_name, *attr_names, &definition)
          unless block_given? ^ attr_names.any?
            raise ArgumentError, 'You must pass either a block or some attribute names (but not both) to `chain`.'
          end

          definition ||= assign_attributes(attr_names)
          define_user_override(method_name, definition) do |*args, &block|
            super(*args, &block)
            @chained_method_clauses.push([method_name, args])
            self
          end
        end

        private

        def assign_attributes(attr_names)
          attr_reader(*attr_names)
          private(*attr_names)

          lambda do |*values|
            attr_names.zip(values) { |name, value| instance_variable_set(:"@#{name}", value) }
          end
        end

        # Expectations inside the block decide the match: their failure is a `false`, not an
        # error, even within `aggregate_failures`.
        def define_match(method_name, options, &match_block)
          define_user_override(method_name, match_block) do |actual|
            @actual = actual
            Support.with_failure_notifier(RAISE_NOTIFIER) { super(*actual_arg_for(match_block)) }
          rescue Expectations::ExpectationNotMetError
            raise if options[:notify_expectation_failures]

            false
          end
        end

        # The user's definition goes into a module beneath the matcher's singleton class, so that
        # ours can wrap it and the user's own methods can still call `super`.
        def define_user_override(method_name, user_def, &our_def)
          @user_method_defs.define_method(method_name, &user_def)
          define_method(method_name, &our_def || -> { super(*actual_arg_for(user_def)) })
        end

        # RSpec 2's names.
        module Deprecated
          { match_for_should: :match, match_for_should_not: :match_when_negated,
            failure_message_for_should: :failure_message,
            failure_message_for_should_not: :failure_message_when_negated }.each do |old_name, new_name|
            define_method(old_name) do |&definition|
              RSpec.deprecate("`#{old_name}`", replacement: "`#{new_name}`")
              __send__(new_name, &definition)
            end
          end
        end
      end
    end
  end
end
