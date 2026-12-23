# frozen_string_literal: true

module RSpec
  module Mocks
    # One mocked method of one object: replaces the method with one that asks the proxy, and
    # holds the stubs and expectations set on it.
    class MethodDouble
      # The module that holds the replacement when the object's class prepends one that defines
      # the method; a singleton method would never be reached.
      class RSpecPrependedModule < Module
      end
      # What a backtrace calls Kernel#inspect. JRuby leaves the module out, TruffleRuby 40 has a helper that asks.
      INSPECT = /\A(?:(?:Kernel#)?inspect|Truffle::Type\.check_funcall_respond_to\?)\z/
      private_constant :RSpecPrependedModule, :INSPECT

      attr_reader :method_name, :object, :expectations, :stubs, :method_stasher

      def initialize(object, method_name, proxy)
        @method_name = method_name
        @object = object
        @proxy = proxy
        @original_visibility = nil
        @method_stasher = InstanceMethodStasher.new(object, method_name)
        @method_is_proxied = false
        @expectations = []
        @stubs = []
      end

      # What `and_call_original` calls: the method, or `method_missing` when there is none.
      def original_implementation_callable
        @original_implementation_callable ||= original_method || method_missing_block
      end

      # Looked up once, before the method is replaced; afterwards there is only ours to find.
      def original_method
        return @original_method if defined?(@original_method)

        @original_method = @method_stasher.original_method || @proxy.original_method_handle_for(method_name)
      end

      def visibility = @proxy.visibility_for(method_name)

      def configure_method
        @original_visibility = visibility
        @method_stasher.stash unless @method_is_proxied
        define_proxy_method
      end

      def define_proxy_method
        return if @method_is_proxied

        original_method
        install_proxy_method(definition_target, @original_visibility || visibility)
        @method_is_proxied = true
      rescue FrozenError
        raise ArgumentError, 'Cannot proxy frozen objects, rspec-mocks relies on proxies for ' \
                             'method stubbing and expectations.'
      end

      ruby2_keywords def proxy_method_invoked(_object, *, &)
        @proxy.message_received(method_name, *, &)
      end

      def stranger_calls? = @proxy.stranger_calls?

      def restore_original_method
        return unless @method_is_proxied

        remove_proxy_method
        @method_stasher.restore
        restore_original_visibility
        @method_is_proxied = false
      rescue FrozenError
        RSpec.warn_with(
          "WARNING: rspec-mocks was unable to restore the original `#{method_name}` " \
          "method on #{object.inspect} because it has been frozen.  If you reuse this " \
          "object, `#{method_name}` will continue to respond with its stub implementation.",
          call_site: nil, use_spec_location_as_call_site: true
        )
      end

      def verify
        expectations.each(&:verify_messages_received)
      end

      def reset
        restore_original_method
        clear
      end

      def clear
        expectations.clear
        stubs.clear
      end

      def add_expectation(error_generator, ordering, expected_from, opts, &)
        configure_method
        expectation = message_expectation_class.new(error_generator, ordering, expected_from, self,
                                                    :expectation, opts, &)
        expectations << expectation
        expectation
      end

      # One that is not waited for: `have_received` checks it against what already happened.
      def build_expectation(error_generator, ordering)
        message_expectation_class.new(error_generator, ordering, IGNORED_BACKTRACE_LINE, self)
      end

      # The newest stub comes first, and so wins.
      def add_stub(error_generator, ordering, expected_from, opts = {}, &)
        configure_method
        stub = message_expectation_class.new(error_generator, ordering, expected_from, self, :stub, opts, &)
        stubs.unshift(stub)
        stub
      end

      def add_simple_stub(response)
        add_simple(stubs, SimpleMessageExpectation.new(method_name, response, nil))
      end

      def add_simple_expectation(response, error_generator, backtrace_line)
        add_simple(expectations,
                   SimpleMessageExpectation.new(method_name, response, error_generator, backtrace_line))
      end

      def add_default_stub(...)
        add_stub(...) if stubs.empty?
      end

      def remove_stub
        Mocks.error_generator.raise_method_not_stubbed_error(method_name) if stubs.empty?
        remove_stub_if_present
      end

      def remove_stub_if_present
        expectations.empty? ? reset : stubs.clear
      end

      private

      def message_expectation_class = MessageExpectation

      def add_simple(collection, message_expectation)
        define_proxy_method
        collection.unshift(message_expectation)
        message_expectation
      end

      def method_missing_block
        proc { |*args, &block| object.__send__(:method_missing, method_name, *args, &block) }.ruby2_keywords
      end

      def object_singleton_class = @object_singleton_class ||= class << @object; self; end

      def install_proxy_method(target, visibility)
        method_double = self
        own = @method_stasher.original_method&.unbind
        asked = :instance_variables_to_inspect if method_name == :respond_to?
        target.__send__(:define_method, method_name) do |*args, &block|
          # Since Ruby 4.0 Kernel#inspect asks this, which is not a call the example made.
          if asked && args.first == asked && INSPECT.match?(caller_locations(1, 1).first.label)
            next super(*args, &block)
          end
          next method_double.proxy_method_invoked(self, *args, &block) unless method_double.stranger_calls?
          # What was there before, for `self`: a subclass has the replacement too. An inherited method
          # may be one that the caller itself has replaced since.
          next own.bind_call(self, *args, &block) if own

          defined?(super) ? super(*args, &block) : method_missing(__method__, *args, &block)
        end
        target.__send__(:ruby2_keywords, method_name)
        target.__send__(visibility, method_name)
      end

      def remove_proxy_method
        definition_target.__send__(:remove_method, method_name)
      rescue NameError
        RSpec.warn_with(
          "WARNING: RSpec could not fully restore #{object.inspect}.#{method_name}, possibly because " \
          'the method has been redefined by something outside of RSpec.'
        )
      end

      def restore_original_visibility
        return unless @original_visibility
        return unless MethodReference.method_defined_at_any_visibility?(object_singleton_class, method_name)

        object_singleton_class.__send__(@original_visibility, method_name)
      end

      def definition_target
        @definition_target ||= prepended_module_in_the_way || object_singleton_class
      end

      def prepended_module_in_the_way
        found = @proxy.prepended_modules.find do |mod|
          RSpecPrependedModule === mod || mod.method_defined?(method_name)
        end
        return found if found.nil? || RSpecPrependedModule === found

        RSpecPrependedModule.new.tap do |mod|
          object_singleton_class.__send__(:prepend, mod)
          @proxy.prepended_modules.unshift(mod)
        end
      end
    end
  end
end
