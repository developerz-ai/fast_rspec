# frozen_string_literal: true

require_relative 'example_group/definition'
require_relative 'example_group/tree'
require_relative 'example_group/execution'

module RSpec
  module Core
    # `describe` and `context` blocks are subclasses of this; each example runs in an instance.
    class ExampleGroup
      extend Hooks
      include MemoizedHelpers
      extend MemoizedHelpers::ClassMethods
      include Pending
      extend SharedExampleGroup
      extend Definition
      extend Tree
      extend Execution

      # A group method was called in an example, or the other way round.
      class WrongScopeError < NoMethodError
      end

      # Not state of the example, so not to be copied from `before(:context)` to examples.
      INTERNAL_INSTANCE_VARIABLES = %i[@__example @__inspect_output @__memoized].freeze

      Definition::EXAMPLE_METHODS.each { |name, metadata| define_example_method(name, metadata) }
      Definition::EXAMPLE_GROUP_METHODS.each { |name, metadata| define_example_group_method(name, metadata) }
      define_nested_shared_group_method :it_behaves_like, 'behaves like'
      define_nested_shared_group_method :it_should_behave_like

      class << self
        private

        def method_missing(name, ...)
          return super unless method_defined?(name)

          raise WrongScopeError,
                "`#{name}` is not available on an example group (e.g. a `describe` or `context` block). It is only " \
                'available from within individual examples (e.g. `it` blocks) or from constructs that run in the ' \
                'scope of an example (e.g. `before`, `let`, etc).'
        end

        def respond_to_missing?(*) = super
      end

      # What the instance of an example is given for `inspect_output`. Its description is asked
      # for when one is shown, which is hardly ever: see `inspect`.
      IN_EXAMPLE = 'example'

      # Libraries read this variable, a string, to tell examples from context hooks.
      def initialize(inspect_output = nil)
        @__inspect_output = inspect_output
        super()
      end

      def described_class = self.class.described_class

      def inspect
        output = @__example ? @__example.inspect_output : @__inspect_output
        "#<#{self.class} #{output || '(no description provided)'}>"
      end

      private

      def method_missing(name, ...)
        unless self.class.respond_to?(name)
          # Ruby then names this object, and not only its class, in the message. RSpec's users
          # know it like that, as rspec gives every instance a singleton class.
          singleton_class
          return super
        end

        raise WrongScopeError,
              "`#{name}` is not available from within an example (e.g. an `it` block) or from constructs that run " \
              'in the scope of an example (e.g. `before`, `let`, etc). It is only available on an example group ' \
              '(e.g. a `describe` or `context` block).'
      end

      def respond_to_missing?(*) = super
    end

    # The scope of `before(:suite)` and `after(:suite)` hooks.
    class AnonymousExampleGroup < ExampleGroup
      def self.metadata = {}
      def self.own_metadata = {}
    end
  end
end

require_relative 'example_group/inclusion_stack_frame'
require_relative 'example_group/constants'
