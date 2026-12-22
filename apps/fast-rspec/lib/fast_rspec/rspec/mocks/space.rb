# frozen_string_literal: true

require 'fast_rspec/rspec/support/reentrant_mutex'

module RSpec
  module Mocks
    # The space outside of examples. Only refuses, so that nothing leaks between them.
    class RootSpace
      %i[proxy_for any_instance_recorder_for any_instance_proxy_for register_constant_mutator
         any_instance_recorders_from_ancestry_of superclass_proxy_for ensure_registered].each do |name|
        define_method(name) do |*_args|
          raise OutsideOfExampleError, 'The use of doubles or partial doubles from rspec-mocks ' \
                                       'outside of the per-test lifecycle is not supported.'
        end
      end

      def reset_all = nil
      def verify_all = nil
      def registered?(_object) = false
      def new_scope = Space.new
    end

    ROOT_SPACE = RootSpace.new
    private_constant :ROOT_SPACE

    # Everything mocked during one scope, by object id.
    class Space
      attr_reader :proxies, :any_instance_recorders, :proxy_mutex, :any_instance_mutex

      def initialize
        @proxies = {}
        @any_instance_recorders = {}
        @constant_mutators = []
        @expectation_ordering = OrderGroup.new
        @proxy_mutex = Support::ReentrantMutex.new
        @any_instance_mutex = Support::ReentrantMutex.new
      end

      def new_scope = NestedSpace.new(self)

      # On a copy: describing a failure can register more proxies.
      def verify_all
        proxies.values.each(&:verify) # rubocop:disable Style/HashEachMethods -- see above
        any_instance_recorders.each_value(&:verify)
      end

      def reset_all
        proxies.each_value(&:reset)
        any_instance_recorders.each_value(&:stop_all_observation!)
        any_instance_recorders.clear
        @constant_mutators.reverse_each(&:idempotently_reset)
      end

      def register_constant_mutator(mutator)
        @constant_mutators << mutator
      end

      def constant_mutator_for(name)
        @constant_mutators.find { |mutator| mutator.full_constant_name == name }
      end

      def any_instance_recorder_for(klass, only_return_existing = false) # rubocop:disable Style/OptionalBooleanParameter -- upstream's signature
        any_instance_mutex.synchronize do
          any_instance_recorders[klass.__id__] || inherited_recorder(klass) ||
            (any_instance_recorders[klass.__id__] = build_recorder(klass) unless only_return_existing)
        end
      end

      def any_instance_proxy_for(klass)
        AnyInstance::Proxy.new(any_instance_recorder_for(klass), proxies_of(klass))
      end

      def proxies_of(klass)
        proxies.values.select { |proxy| klass === proxy.object } # rubocop:disable Style/CaseEquality -- as above
      end

      def proxy_for(object)
        proxy_mutex.synchronize do
          proxies[object.__id__] || inherited_proxy(object) || (proxies[object.__id__] = build_proxy(object))
        end
      end
      alias ensure_registered proxy_for

      # Looking for a class's ancestors is not doubling them: no callbacks.
      def superclass_proxy_for(klass)
        proxy_mutex.synchronize do
          proxies[klass.__id__] ||= build_class_proxy(klass, ->(_reference) {})
        end
      end

      def registered?(object) = proxies.key?(object.__id__)

      def any_instance_recorders_from_ancestry_of(object)
        return [] if any_instance_recorders.empty?

        singleton = class << object; self; end
        singleton.ancestors.filter_map { |klass| any_instance_recorders[klass.__id__] }
      end

      private

      def inherited_proxy(_object) = nil
      def inherited_recorder(_klass) = nil

      def build_recorder(klass)
        WorkerState.current.claim_what_is_shared
        AnyInstance::Recorder.new(klass)
      end

      def build_proxy(object)
        WorkerState.current.claim_what_is_shared if shared?(object)
        case object
        when nil then ProxyForNil.new(@expectation_ordering)
        when TestDouble then object.__build_mock_proxy_unless_expired(@expectation_ordering)
        when Class then build_class_proxy(object, VERIFYING_DOUBLE_CALLBACKS)
        else
          type = Mocks.configuration.verify_partial_doubles? ? VerifyingPartialDoubleProxy : PartialDoubleProxy
          type.new(object, @expectation_ordering)
        end
      end

      # Whether other workers use it for certain. Most stubs are on objects of the example's own.
      def shared?(object)
        return !(TestDouble === object) if Module === object # a class_double is a module

        nil.equal?(object) || ENV.equal?(object)
      end

      def build_class_proxy(klass, callbacks)
        if Mocks.configuration.verify_partial_doubles?
          VerifyingPartialClassDoubleProxy.new(self, klass, @expectation_ordering, callbacks)
        else
          PartialClassDoubleProxy.new(self, klass, @expectation_ordering)
        end
      end
    end

    VERIFYING_DOUBLE_CALLBACKS = lambda do |reference|
      Mocks.configuration.verifying_double_callbacks.each { |callback| callback.call(reference) }
    end
    private_constant :VERIFYING_DOUBLE_CALLBACKS

    # A scope within another, whose doubles stay usable.
    class NestedSpace < Space
      def initialize(parent)
        @parent = parent
        super()
      end

      def proxies_of(klass) = super + @parent.proxies_of(klass)
      def constant_mutator_for(name) = super || @parent.constant_mutator_for(name)
      def registered?(object) = super || @parent.registered?(object)

      private

      def inherited_proxy(object) = @parent.proxies[object.__id__]
      def inherited_recorder(klass) = @parent.any_instance_recorders[klass.__id__]
    end
  end
end
