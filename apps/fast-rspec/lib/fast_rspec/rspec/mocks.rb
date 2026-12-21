# frozen_string_literal: true

require 'fast_rspec/rspec/support'
require 'fast_rspec/rspec/support/caller_filter'
require 'fast_rspec/rspec/support/warnings'

module RSpec
  Support.define_optimized_require_for_rspec(:mocks) { |path| require "rspec/#{path}" }

  # Test doubles, stubs and message expectations. All of them live in a space, which exists
  # from `setup` to `teardown`.
  module Mocks
    # Stands in for the call site where there is none worth showing.
    IGNORED_BACKTRACE_LINE = 'this backtrace line is ignored'

    { 'any_instance' => %i[AnyInstance],
      'marshal_extension' => %i[MarshalExtension],
      'message_chain' => %i[ExpectChain MessageChain StubChain],
      'mutate_const' => %i[Constant ConstantMutator],
      'method_reference' => %i[ClassNewMethodReference InstanceMethodReference MethodReference ObjectMethodReference],
      'object_reference' => %i[DirectObjectReference NamedObjectReference ObjectReference],
      'verifying_double' => %i[ClassVerifyingDouble InstanceVerifyingDouble ObjectVerifyingDouble VerifyingDouble],
      'verifying_message_expectation' => %i[VerifyingMessageExpectation],
      'verifying_proxy' => %i[VerifyingPartialClassDoubleProxy VerifyingPartialDoubleProxy VerifyingProxy] }
      .each do |file, constants|
        constants.each { |name| autoload name, "fast_rspec/rspec/mocks/#{file}" }
      end

    module Matchers
      # Marks what `expect(...).to` accepts when rspec-mocks is used without rspec-expectations.
      module Matcher; end

      autoload :ExpectationCustomization, 'fast_rspec/rspec/mocks/matchers/expectation_customization'
      autoload :HaveReceived,             'fast_rspec/rspec/mocks/matchers/have_received'
      autoload :Receive,                  'fast_rspec/rspec/mocks/matchers/receive'
      autoload :ReceiveMessageChain,      'fast_rspec/rspec/mocks/matchers/receive_message_chain'
      autoload :ReceiveMessages,          'fast_rspec/rspec/mocks/matchers/receive_messages'
    end

    class << self
      # The current scope's space; outside of any, one that refuses to be used.
      def space = WorkerState.current.space

      def setup
        WorkerState.isolate_worker_thread
        WorkerState.current.enter_scope
      end

      def verify
        WorkerState.current.used_space&.verify_all
      end

      def teardown
        state = WorkerState.current
        state.used_space&.reset_all
        state.leave_scope
      end

      def with_temporary_scope
        setup
        begin
          result = yield
          verify
          result
        ensure
          teardown
        end
      end

      def allow_message(subject, message, opts = {}, &)
        space.proxy_for(subject).add_stub(message, opts, &)
      end

      def expect_message(subject, message, opts = {}, &)
        space.proxy_for(subject).add_message_expectation(message, opts, &)
      end
    end
  end
end

require 'fast_rspec/rspec/mocks/errors'
require 'fast_rspec/rspec/mocks/worker_state'
require 'fast_rspec/rspec/mocks/instance_method_stasher'
require 'fast_rspec/rspec/mocks/method_double'
require 'fast_rspec/rspec/mocks/argument_matchers'
require 'fast_rspec/rspec/mocks/argument_list_matcher'
require 'fast_rspec/rspec/mocks/example_methods'
require 'fast_rspec/rspec/mocks/proxy'
require 'fast_rspec/rspec/mocks/test_double'
require 'fast_rspec/rspec/mocks/message_expectation'
require 'fast_rspec/rspec/mocks/order_group'
require 'fast_rspec/rspec/mocks/error_generator'
require 'fast_rspec/rspec/mocks/space'
require 'fast_rspec/rspec/mocks/targets'
require 'fast_rspec/rspec/mocks/configuration'
require 'fast_rspec/rspec/mocks/version'
