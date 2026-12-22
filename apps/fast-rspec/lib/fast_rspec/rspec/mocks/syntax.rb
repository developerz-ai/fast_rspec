# frozen_string_literal: true

module RSpec
  module Mocks
    # Switches the expect and should syntaxes on and off by defining and undefining methods.
    module Syntax
      SHOULD_METHODS = %i[
        should_receive should_not_receive stub unstub stub_chain as_null_object null_object? received_message?
      ].freeze
      EXPECT_METHODS = %i[
        receive receive_messages receive_message_chain allow expect_any_instance_of allow_any_instance_of
      ].freeze
      private_constant :SHOULD_METHODS, :EXPECT_METHODS

      class << self
        def warn_about_should!
          @warn_about_should = true
        end

        def warn_unless_should_configured(
          method_name, replacement = 'the new `:expect` syntax or explicitly enable `:should`'
        )
          return unless @warn_about_should

          RSpec.deprecate("Using `#{method_name}` from rspec-mocks' old `:should` syntax " \
                          'without explicitly enabling the syntax', replacement: replacement)
          @warn_about_should = false
        end

        def enable_should(syntax_host = default_should_syntax_host)
          @warn_about_should = false if syntax_host == default_should_syntax_host
          return if should_enabled?(syntax_host)

          define_should_methods(syntax_host)
          define_any_instance unless Class.respond_to?(:any_instance)
        end

        def disable_should(syntax_host = default_should_syntax_host)
          return unless should_enabled?(syntax_host)

          SHOULD_METHODS.each { |name| syntax_host.__send__(:undef_method, name) }
          Class.__send__(:undef_method, :any_instance)
        end

        def enable_expect(syntax_host = ExampleMethods)
          return if expect_enabled?(syntax_host)

          define_expect_methods(syntax_host)
          ExampleMethods::ExpectHost.class_exec do
            def expect(target) = ExpectationTarget.new(target)
          end
        end

        def disable_expect(syntax_host = ExampleMethods)
          return unless expect_enabled?(syntax_host)

          EXPECT_METHODS.each { |name| syntax_host.__send__(:undef_method, name) }
          ExampleMethods::ExpectHost.__send__(:undef_method, :expect)
        end

        def should_enabled?(syntax_host = default_should_syntax_host) = syntax_host.method_defined?(:should_receive)

        def expect_enabled?(syntax_host = ExampleMethods) = syntax_host.method_defined?(:allow)

        # BasicObject, unless something was included into Object's own ancestry above it.
        def default_should_syntax_host
          ::Object.ancestors.last.equal?(::BasicObject) ? ::BasicObject : ::Object
        end

        private

        # Constants are written from the root, as the host may be a BasicObject.
        def define_should_methods(syntax_host) # rubocop:disable Metrics/AbcSize, Metrics/MethodLength -- a list of definitions
          syntax_host.class_exec do # rubocop:disable Metrics/BlockLength
            def should_receive(message, opts = {}, &)
              ::RSpec::Mocks::Syntax.warn_unless_should_configured(:should_receive)
              ::RSpec::Mocks.expect_message(self, message, opts, &)
            end

            def should_not_receive(message, &)
              ::RSpec::Mocks::Syntax.warn_unless_should_configured(:should_not_receive)
              ::RSpec::Mocks.expect_message(self, message, {}, &).never
            end

            def stub(message_or_hash, opts = {}, &)
              ::RSpec::Mocks::Syntax.warn_unless_should_configured(:stub)
              if ::Hash === message_or_hash
                message_or_hash.each { |message, value| stub(message).and_return(value) }
              else
                ::RSpec::Mocks.allow_message(self, message_or_hash, opts, &)
              end
            end

            def unstub(message)
              ::RSpec::Mocks::Syntax.warn_unless_should_configured(
                :unstub, '`allow(...).to receive(...).and_call_original` or explicitly enable `:should`'
              )
              ::RSpec::Mocks.space.proxy_for(self).remove_stub(message)
            end

            def stub_chain(*chain, &)
              ::RSpec::Mocks::Syntax.warn_unless_should_configured(:stub_chain)
              ::RSpec::Mocks::StubChain.stub_chain_on(self, *chain, &)
            end

            def as_null_object
              ::RSpec::Mocks::Syntax.warn_unless_should_configured(:as_null_object)
              @_null_object = true
              ::RSpec::Mocks.space.proxy_for(self).as_null_object
            end

            def null_object?
              ::RSpec::Mocks::Syntax.warn_unless_should_configured(:null_object?)
              defined?(@_null_object)
            end

            def received_message?(message, *args, &block)
              ::RSpec::Mocks::Syntax.warn_unless_should_configured(:received_message?)
              ::RSpec::Mocks.space.proxy_for(self).received_message?(message, *args, &block)
            end
          end
        end

        def define_any_instance
          Class.class_exec do
            def any_instance
              ::RSpec::Mocks::Syntax.warn_unless_should_configured(:any_instance)
              ::RSpec::Mocks.space.any_instance_proxy_for(self)
            end
          end
        end

        def define_expect_methods(syntax_host)
          syntax_host.class_exec do
            def receive(method_name, &block) = Matchers::Receive.new(method_name, block)

            def receive_messages(message_return_value_hash, &block)
              matcher = Matchers::ReceiveMessages.new(message_return_value_hash)
              matcher.warn_about_block if block
              matcher
            end

            def receive_message_chain(*messages, &) = Matchers::ReceiveMessageChain.new(messages, &)

            def allow(target) = AllowanceTarget.new(target)
            def expect_any_instance_of(klass) = AnyInstanceExpectationTarget.new(klass)
            def allow_any_instance_of(klass) = AnyInstanceAllowanceTarget.new(klass)
          end
        end
      end
    end
  end
end
