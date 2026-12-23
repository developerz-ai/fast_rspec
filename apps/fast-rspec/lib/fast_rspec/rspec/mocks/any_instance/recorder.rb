# frozen_string_literal: true

require 'fast_rspec/rspec/mocks/any_instance'

module RSpec
  module Mocks
    module AnyInstance
      # Replaces methods of one class, remembers what was asked of its instances, and restores
      # the methods.
      class Recorder
        # Where the original goes while it is replaced.
        def self.alias_for(method_name) = :"__#{method_name}_without_any_instance__"

        # stubs holds the stubs that were played back, by method name.
        attr_reader :message_chains, :stubs, :klass

        def initialize(klass)
          @klass = klass
          @message_chains = MessageChains.new
          @stubs = Hash.new { |hash, name| hash[name] = [] }
          @observed_methods = []
          @played_methods = {}
          @originals = {}
          @worker = WorkerState.current
          @expectation_set = false

          return unless Mocks.configuration.verify_partial_doubles?

          Mocks.configuration.verifying_double_callbacks.each { |callback| callback.call(ObjectReference.for(klass)) }
        end

        def stub(method_name, &)
          observe!(method_name)
          message_chains.add(method_name, StubChain.new(self, method_name, &))
        end

        def stub_chain(*names_and_optional_return_values, &)
          add_chain_of(StubChainChain, names_and_optional_return_values, &)
        end

        def expect_chain(*names_and_optional_return_values, &)
          @expectation_set = true
          add_chain_of(ExpectChainChain, names_and_optional_return_values, &)
        end

        def should_receive(method_name, &)
          @expectation_set = true
          observe!(method_name)
          message_chains.add(method_name, PositiveExpectationChain.new(self, method_name, &))
        end

        def should_not_receive(method_name, &)
          should_receive(method_name, &).never
        end

        def unstub(method_name)
          unless @observed_methods.include?(method_name.to_sym)
            AnyInstance.error_generator.raise_method_not_stubbed_error(method_name)
          end
          message_chains.remove_stub_chains_for!(method_name)
          stubs[method_name].clear
          stop_observing!(method_name) unless message_chains.has_expectation?(method_name)
        end

        def verify
          return if !@expectation_set || message_chains.all_expectations_fulfilled?

          AnyInstance.error_generator.raise_second_instance_received_message_error(
            message_chains.unfulfilled_expectations
          )
        end

        def stop_all_observation!
          @observed_methods.each { |method_name| restore_method!(method_name) }
        end

        # Called when an instance first gets the message; its own proxy takes over from here.
        def playback!(instance, method_name)
          Mocks.space.ensure_registered(instance)
          message_chains.playback!(instance, method_name)
          @played_methods[method_name] = instance
          return unless message_chains.has_expectation?(method_name)

          message_chains.received_expected_message!(method_name)
          expect_no_other_instance(method_name)
        end

        # Instances that other workers use go on as if nothing had been replaced.
        def stranger_calls? = @worker.stranger_calls?

        ruby2_keywords def call_original(instance, method_name, *, &)
          original = @originals[method_name.to_sym]
          return instance.__send__(:method_missing, method_name, *, &) unless original

          original.bind_call(instance, *, &)
        end

        def instance_that_received(method_name) = @played_methods[method_name]

        def already_observing?(method_name)
          @observed_methods.include?(method_name) || ancestors_observing(method_name).any?
        end

        # An instance that had a stub of its own got the message without coming through here.
        def notify_received_message(_object, message, args, _block)
          fulfilled = false
          message_chains.each_unfulfilled_expectation_matching(message, *args) do |chain|
            fulfilled = true
            chain.expectation_fulfilled!
          end
          expect_no_other_instance(message) if fulfilled
        end

        protected

        def stop_observing!(method_name)
          restore_method!(method_name)
          @observed_methods.delete(method_name)
          ancestors_observing(method_name).each do |ancestor|
            Mocks.space.any_instance_recorder_for(ancestor).stop_observing!(method_name)
          end
        end

        private

        def add_chain_of(type, names_and_optional_return_values, &)
          first, *rest = names_and_optional_return_values
          names = first.to_s.split('.').map(&:to_sym)
          observe!(names.first)
          message_chains.add(names.first, type.new(self, *names, *rest, &))
        end

        def ancestors_observing(method_name)
          @klass.ancestors.select do |ancestor|
            ancestor != @klass && Mocks.space.any_instance_recorder_for(ancestor, true)&.already_observing?(method_name)
          end
        end

        def observe!(method_name)
          ensure_can_be_replaced(method_name)
          stop_observing!(method_name) if already_observing?(method_name)
          @observed_methods << method_name
          backup_method!(method_name)

          recorder = self
          visibility = @klass.private_method_defined?(method_name) ? :private : :public
          replace_method(method_name, visibility) do |*args, &block|
            next recorder.call_original(self, method_name, *args, &block) if recorder.stranger_calls?

            recorder.playback!(self, method_name)
            __send__(method_name, *args, &block)
          end
        end

        def expect_no_other_instance(method_name)
          restore_method!(method_name)
          backup_method!(method_name)

          recorder = self
          replace_method(method_name, :public) do |*args, &block|
            next recorder.call_original(self, method_name, *args, &block) if recorder.stranger_calls?

            ivars = instance_variables.map { |name| "#{name}=#{instance_variable_get(name)}" }
            AnyInstance.error_generator.raise_message_already_received_by_other_instance_error(
              method_name, "#<#{self.class}:#{object_id} #{ivars.join(', ')}>",
              recorder.instance_that_received(method_name)
            )
          end
        end

        def replace_method(method_name, visibility, &)
          @klass.__send__(:define_method, method_name, &)
          @klass.__send__(:ruby2_keywords, method_name)
          @klass.__send__(visibility, method_name)
        end

        def ensure_can_be_replaced(method_name)
          prepended = Mocks::Proxy.prepended_modules_of(@klass).find do |mod|
            MethodReference.method_defined_at_any_visibility?(mod, method_name)
          end
          AnyInstance.error_generator.raise_not_supported_with_prepend_error(method_name, prepended) if prepended

          configuration = Mocks.configuration
          return if !configuration.verify_partial_doubles? || defined_on_klass?(method_name) ||
                    configuration.temporarily_suppress_partial_double_verification

          AnyInstance.error_generator.raise_does_not_implement_error(@klass, method_name)
        end

        def defined_on_klass?(method_name)
          MethodReference.method_defined_at_any_visibility?(@klass, method_name)
        end

        def backup_method!(method_name)
          return unless defined_on_klass?(method_name)

          @originals[method_name.to_sym] ||= @klass.instance_method(method_name)
          @klass.__send__(:alias_method, Recorder.alias_for(method_name), method_name)
        end

        # An inherited method comes back by itself once the replacement is gone.
        def restore_method!(method_name)
          alias_name = Recorder.alias_for(method_name)
          return @klass.__send__(:remove_method, method_name) unless defined_on_klass?(alias_name)
          return unless @klass.instance_method(method_name).owner == @klass

          @klass.__send__(:remove_method, method_name)
          @klass.__send__(:alias_method, method_name, alias_name) if @originals[method_name.to_sym].owner == @klass
          @klass.__send__(:remove_method, alias_name)
        end
      end
    end
  end
end
