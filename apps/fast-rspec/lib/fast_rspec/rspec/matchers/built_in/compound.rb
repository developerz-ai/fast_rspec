# frozen_string_literal: true

module RSpec
  module Matchers
    module BuiltIn
      # `a.and b` and `a.or b`.
      class Compound < BaseMatcher
        # rubocop:disable Naming/VariableNumber -- the readers are public upstream
        attr_reader :matcher_1, :matcher_2, :evaluator

        # Hand-written matchers need not implement the optional questions.
        def self.ask(matcher, question, default)
          matcher.public_send(question)
        rescue NoMethodError
          default
        end

        def initialize(matcher_1, matcher_2)
          super()
          @matcher_1 = matcher_1
          @matcher_2 = matcher_2
        end

        def does_not_match?(_actual)
          raise NotImplementedError,
                "`expect(...).not_to matcher.#{conjunction} matcher` " \
                'is not supported, since it creates a bit of an ambiguity. Instead, define negated versions ' \
                'of whatever matchers you wish to negate with `RSpec::Matchers.define_negated_matcher` and ' \
                "use `expect(...).to matcher.#{conjunction} matcher`."
        end

        def description = "#{matcher_1.description} #{conjunction} #{matcher_2.description}"

        def supports_block_expectations?
          matchers.all? { |matcher| Compound.ask(matcher, :supports_block_expectations?, false) }
        end

        def supports_value_expectations?
          matchers.all? { |matcher| Compound.ask(matcher, :supports_value_expectations?, true) }
        end

        def expects_call_stack_jump?
          matchers.any? { |matcher| Compound.ask(matcher, :expects_call_stack_jump?, false) }
        end

        def diffable? = matchers.any? { |matcher| Compound.ask(matcher, :diffable?, false) }

        def expected
          MultiMatcherDiff.for_many_matchers(diffable_matcher_list) if evaluator
        end

        protected

        # The matchers that failed and have something to diff, through nested compounds.
        def diffable_matcher_list
          matchers.flat_map do |matcher|
            next [] if evaluator.matcher_matches?(matcher) || !Compound.ask(matcher, :diffable?, false)

            Compound === matcher ? matcher.diffable_matcher_list : [matcher]
          end
        end

        private

        def matchers = [matcher_1, matcher_2]

        def match(_expected, actual)
          evaluator_class =
            if supports_block_expectations? && Proc === actual then NestedEvaluator
            elsif supports_value_expectations? then SequentialEvaluator
            else
              raise "Block and value matchers can't be combined in a compound expectation " \
                    "(#{matcher_1.description}, #{matcher_2.description})"
            end
          @evaluator = evaluator_class.new(actual, matcher_1, matcher_2)
        end

        def matcher_1_matches? = evaluator.matcher_matches?(matcher_1)
        def matcher_2_matches? = evaluator.matcher_matches?(matcher_2)

        def compound_failure_message
          "#{indent(matcher_1.failure_message.sub(/\n+\z/, ''))}\n\n...#{conjunction}:\n\n" \
            "#{indent(matcher_2.failure_message.sub(/\A\n+/, ''))}"
        end

        def indent(text) = text.gsub(/^(?=.*\S)/, '   ')

        def initialize_copy(other)
          @matcher_1 = @matcher_1.clone
          @matcher_2 = @matcher_2.clone
          super
        end

        # For values. A matcher is asked once, and only if the answer matters. The message and the diff want
        # to know again, and each `and` of a chain would pass that on to the ones before it twice over.
        class SequentialEvaluator
          def initialize(actual, *)
            @actual = actual
            @results = {}.compare_by_identity
          end

          def matcher_matches?(matcher)
            @results.fetch(matcher) { @results[matcher] = matcher.matches?(@actual) }
          end
        end

        # For blocks, which must run only once: one matcher runs a block that has the other
        # matcher run the real one.
        class NestedEvaluator
          def initialize(actual, matcher_1, matcher_2)
            @actual = actual
            @matcher_1 = matcher_1
            @matcher_2 = matcher_2
            @results = {}.compare_by_identity

            inner, outer = nesting_order
            @results[outer] = outer.matches?(
              proc { |*args| @results[inner] = inner.matches?(inner_block(args)) }
            )
          end

          def matcher_matches?(matcher)
            @results.fetch(matcher) do
              raise ArgumentError, "Your #{matcher.description} has no match " \
                                   'results, this can occur when an unexpected call stack or ' \
                                   'local jump occurs. Perhaps one of your matchers needs to ' \
                                   'declare `expects_call_stack_jump?` as `true`?'
            end
          end

          private

          # Passes on what the outer matcher gives its block, such as a yield probe.
          def inner_block(outer_args)
            return @actual if outer_args.empty?

            proc do |*inner_args|
              unless inner_args.empty?
                raise ArgumentError, "#{conflict} since both matchers pass arguments to the block."
              end

              @actual.call(*outer_args)
            end
          end

          # A matcher that expects an exception or a throw has to see it first.
          def nesting_order
            return [@matcher_1, @matcher_2] unless jumps?(@matcher_2)
            return [@matcher_2, @matcher_1] unless jumps?(@matcher_1)

            raise ArgumentError, "#{conflict} because they both expect a call stack jump."
          end

          def jumps?(matcher) = Compound.ask(matcher, :expects_call_stack_jump?, false)

          def conflict
            "(#{@matcher_1.description}) and (#{@matcher_2.description}) " \
              'cannot be combined in a compound expectation'
          end
        end
        private_constant :SequentialEvaluator, :NestedEvaluator

        class And < self
          def failure_message
            if matcher_1_matches? then matcher_2.failure_message
            elsif matcher_2_matches? then matcher_1.failure_message
            else compound_failure_message
            end
          end

          private

          def match(*)
            super
            matcher_1_matches? && matcher_2_matches?
          end

          def conjunction = 'and'
        end

        class Or < self
          def failure_message = compound_failure_message

          private

          def match(*)
            super
            matcher_1_matches? || matcher_2_matches?
          end

          def conjunction = 'or'
        end
        # rubocop:enable Naming/VariableNumber
      end
    end
  end
end
