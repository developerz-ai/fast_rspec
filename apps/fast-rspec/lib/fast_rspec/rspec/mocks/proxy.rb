# frozen_string_literal: true

require 'fast_rspec/rspec/support/mutex'

module RSpec
  module Mocks
    # Everything known about one mocked object: its method doubles and the messages it got.
    class Proxy
      # A received message, equal to the expectations it satisfies.
      SpecificMessage = Struct.new(:object, :message, :args) do
        def ==(other) = other.orig_object == object && other.matches?(message, *args)
      end

      NO_OPTIONS = {}.freeze
      private_constant :NO_OPTIONS

      attr_reader :object

      # The modules ahead of a class in its own ancestry.
      def self.prepended_modules_of(klass)
        ancestors = klass.ancestors
        ancestors.first(ancestors.index(klass) || 0)
      end

      def initialize(object, order_group)
        if Symbol === object
          raise ArgumentError, "Cannot proxy frozen objects. Symbols such as #{object} cannot be mocked or stubbed."
        end

        @object = object
        @order_group = order_group
        @error_generator = ErrorGenerator.new(object)
        @messages_received = []
        @messages_received_mutex = Support::Mutex.new
        @null_object = false
        @failing_in = nil
        @method_doubles = {}
      end

      # Verifying proxies raise unless the doubled thing has the method.
      def ensure_implemented(_method_name) = nil

      def null_object? = @null_object

      def as_null_object
        @null_object = true
        object
      end

      def original_method_handle_for(_message) = nil

      def visibility_for(_method_name) = :public

      # A double answers whoever gets hold of it.
      def stranger_calls? = false

      # Nobody prepends to a double.
      def prepended_modules = []

      def add_message_expectation(method_name, opts = NO_OPTIONS, &block)
        location = opts.fetch(:expected_from) { CallerFilter.first_non_rspec_line }
        method_double = method_double_for(method_name)
        if null_object? && !block
          method_double.add_default_stub(@error_generator, @order_group, location, opts) { object }
        end
        method_double.add_expectation(@error_generator, @order_group, location, opts, &block)
      end

      def add_simple_expectation(method_name, response, location)
        method_double_for(method_name).add_simple_expectation(response, @error_generator, location)
      end

      def build_expectation(method_name)
        method_double_for(method_name).build_expectation(@error_generator, @order_group)
      end

      def add_stub(method_name, opts = NO_OPTIONS, &)
        location = opts.fetch(:expected_from) { CallerFilter.first_non_rspec_line }
        method_double_for(method_name).add_stub(@error_generator, @order_group, location, opts, &)
      end

      def add_simple_stub(method_name, response)
        method_double_for(method_name).add_simple_stub(response)
      end

      def remove_stub(method_name)
        method_double_for(method_name).remove_stub
      end

      def remove_stub_if_present(method_name)
        method_double_for(method_name).remove_stub_if_present
      end

      def method_double_if_exists_for_message(message) = @method_doubles[message.to_sym]

      def verify
        @method_doubles.each_value(&:verify)
      end

      def reset
        @messages_received_mutex.synchronize { @messages_received.clear }
      end

      def received_message?(method_name, *args, &block)
        received_messages.include?([method_name, args, block])
      end

      # Runs what was received so far through an expectation of `have_received`.
      def replay_received_message_on(expectation, &block)
        method_name = expectation.message
        method_double = method_double_for(method_name)
        @error_generator.raise_expectation_on_mocked_method(method_name) if method_double.expectations.any?
        unless null_object? || method_double.stubs.any?
          @error_generator.raise_expectation_on_unstubbed_method(method_name)
        end

        received_messages.each do |name, args, received_block|
          next unless expectation.matches?(name, *args)

          expectation.safe_invoke(nil)
          block&.call(*args, &received_block)
        end
      end

      def check_for_unexpected_arguments(expectation)
        messages = received_messages
        return if messages.empty? || messages.any? { |name, args, _| expectation.matches?(name, *args) }

        other_args = messages.select { |name, args, _| expectation.matches_name_but_not_args(name, *args) }
        expectation.raise_unexpected_message_args_error(other_args.map { |_, args, _| args }) if other_args.any?
      end

      ruby2_keywords def record_message_received(message, *args, &block)
        @order_group.invoked(SpecificMessage.new(object, message, args))
        @messages_received_mutex.synchronize { @messages_received << [message, args, block] }
      end

      # The heart of it: decides what answers a message.
      ruby2_keywords def message_received(message, *args, &block)
        record_message_received(message, *args, &block)

        method_double = method_double_for(message)
        expectation = matching_expectation(method_double, message, args)
        stub = method_double.stubs.find { |candidate| candidate.matches?(message, *args) }

        if stub && (expectation.nil? || expectation.called_max_times?)
          expectation.increase_actual_received_count! if expectation&.actual_received_count_matters?
          advise_almost_matching_expectation(method_double, message, args)
          stub.invoke(nil, *args, &block)
        elsif expectation
          expectation.unadvise
          expectation.invoke(stub, *args, &block)
        else
          unmatched_message_received(method_double, message, args, block)
        end
      end

      def raise_unexpected_message_error(method_name, args)
        @error_generator.raise_unexpected_message_error(method_name, args)
      end

      # For message chains, which build on what is already there.
      def find_matching_expectation(message) = matching_expectation(method_double_for(message), message, [])

      def find_matching_method_stub(message)
        method_double_for(message).stubs.find { |stub| stub.matches?(message) }
      end

      private

      def received_messages = @messages_received_mutex.synchronize { @messages_received.dup }

      def method_double_for(message)
        name = message.to_sym
        @method_doubles[name] ||= build_method_double(name)
      end

      def build_method_double(name) = MethodDouble.new(object, name, self)

      # Wording the failure inspects the object; if that calls the mocked method, let the original
      # answer instead of failing without end.
      def unexpected_arguments(method_double, args, block)
        return method_double.original_method.call(*args, &block) if @failing_in.equal?(Thread.__fast_rspec_current)

        begin
          @failing_in = Thread.__fast_rspec_current if method_double.original_method
          yield
        ensure
          @failing_in = nil
        end
      end

      # There is a method double, but nothing on it fits these arguments.
      def unmatched_message_received(method_double, message, args, block)
        if (expectation = almost_matching_expectation(method_double, message, args))
          almost_matched(expectation, method_double, args, block)
        elsif (stub = method_double.stubs.find { |candidate| candidate.matches_name_but_not_args(message, *args) })
          stub.advise(*args)
          @error_generator.raise_missing_default_stub_error(stub, [args])
        elsif Class === object
          object.superclass.__send__(message, *args, &block)
        else
          object.__send__(:method_missing, message, *args, &block)
        end
      end

      def almost_matched(expectation, method_double, args, block)
        if null_object?
          expectation.advise(*args) unless expectation.expected_messages_received?
        elsif method_double.expectations.any?(&:negative?)
          return
        end

        unexpected_arguments(method_double, args, block) { expectation.raise_unexpected_message_args_error([args]) }
      end

      # A stub takes the call, but the expectation's failure should mention it.
      def advise_almost_matching_expectation(method_double, message, args)
        almost = almost_matching_expectation(method_double, message, args)
        almost.advise(*args) if almost && !almost.expected_messages_received?
      end

      def matching_expectation(method_double, message, args)
        best_expectation(method_double) { |expectation| expectation.matches?(message, *args) }
      end

      def almost_matching_expectation(method_double, message, args)
        best_expectation(method_double) { |expectation| expectation.matches_name_but_not_args(message, *args) }
      end

      # Prefers one that still waits for calls.
      def best_expectation(method_double)
        exhausted = nil
        method_double.expectations.each do |expectation|
          next unless yield(expectation)
          return expectation unless expectation.called_max_times?

          exhausted ||= expectation
        end
        exhausted
      end
    end

    class TestDoubleProxy < Proxy
      def reset
        @method_doubles.clear
        object.__disallow_further_usage!
        super
      end
    end

    # For real objects, whose methods have to come back.
    class PartialDoubleProxy < Proxy
      def initialize(...)
        super
        @worker = WorkerState.current
      end

      def stranger_calls? = @worker.stranger_calls?

      def original_method_handle_for(message)
        message = AnyInstance::Recorder.alias_for(message) if observed_by_any_instance?(message)
        Support.method_handle_if_any(object, message)
      rescue NameError # a BasicObject has no `class` to look for recorders of
        nil
      end

      def add_simple_expectation(method_name, response, location)
        method_double_for(method_name).configure_method
        super
      end

      def add_simple_stub(method_name, response)
        method_double_for(method_name).configure_method
        super
      end

      def visibility_for(method_name)
        MethodReference.method_visibility_for(object, method_name) || :public
      end

      def prepended_modules
        @prepended_modules ||= Proxy.prepended_modules_of(class << object; self; end)
      end

      def reset
        @method_doubles.each_value(&:reset)
        super
      end

      ruby2_keywords def message_received(message, *args, &block)
        @worker.space.any_instance_recorders_from_ancestry_of(object).each do |recorder|
          recorder.notify_received_message(object, message, args, block)
        end
        super
      end

      private

      def observed_by_any_instance?(message)
        space = @worker.space
        return false if space.any_instance_recorders.empty?

        klass = object.class
        while klass
          return true if space.any_instance_recorder_for(klass, true)&.already_observing?(message)

          klass = klass.superclass
        end
        false
      end
    end

    # A subclass that was not mocked itself still inherits its superclass's stubs, so the
    # original of a class method has to be sought in the superclasses' proxies too.
    module PartialClassDoubleProxyMethods
      def initialize(source_space, *)
        @source_space = source_space
        super(*)
      end

      def original_method_handle_for(message)
        original = superclass_proxy&.original_unbound_method_handle_from_ancestor_for(message.to_sym)
        original ? original.bind(object) : super
      end

      protected

      def original_unbound_method_handle_from_ancestor_for(message)
        method_double_from_ancestor_for(message)&.original_method&.unbind
      end

      def method_double_from_ancestor_for(message)
        @method_doubles[message] || superclass_proxy&.method_double_from_ancestor_for(message)
      end

      private

      def superclass_proxy
        return @superclass_proxy if defined?(@superclass_proxy)

        superclass = object.superclass
        @superclass_proxy = superclass && @source_space.superclass_proxy_for(superclass)
      end
    end

    class PartialClassDoubleProxy < PartialDoubleProxy
      include PartialClassDoubleProxyMethods
    end

    # Mocking nil is usually a mistake, so it warns or raises as configured.
    class ProxyForNil < PartialDoubleProxy
      attr_accessor :disallow_expectations, :warn_about_expectations

      def initialize(order_group)
        allowed = Mocks.configuration.allow_message_expectations_on_nil
        @disallow_expectations = allowed == false
        @warn_about_expectations = allowed.nil?
        super(nil, order_group)
      end

      def add_message_expectation(method_name, ...)
        object_to(method_name)
        super
      end

      def add_stub(method_name, ...)
        object_to(method_name)
        super
      end

      private

      def object_to(method_name)
        if disallow_expectations
          @error_generator.raise_expectation_on_nil_error(method_name)
        elsif warn_about_expectations
          RSpec.warning(@error_generator.expectation_on_nil_message(method_name))
        end
      end
    end
  end
end
