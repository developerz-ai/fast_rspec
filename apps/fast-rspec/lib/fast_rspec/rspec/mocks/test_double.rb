# frozen_string_literal: true

module RSpec
  module Mocks
    # Makes an instance of the including class answer only what it was told to.
    module TestDouble
      # What a null object says when Ruby itself tries to convert it.
      IMPLICIT_CONVERSIONS = %i[to_ary to_a].freeze
      private_constant :IMPLICIT_CONVERSIONS

      def initialize(name = nil, stubs = {})
        @__expired = false
        if Hash === name && stubs.empty?
          stubs = name
          name = nil
        end
        @name = name
        stubs.each_pair { |message, response| __mock_proxy.add_simple_stub(message, response) }
      end

      def as_null_object = __mock_proxy.as_null_object

      def null_object? = __mock_proxy.null_object?

      # So that a double equals the proxy a partial double of it would be compared with.
      def ==(other) = other == __mock_proxy

      def inspect = TestDoubleFormatter.format(self)

      # Without angle brackets, which HTML formatters and logs would swallow.
      def to_s = inspect.tr('<', '[').tr('>', ']')

      def respond_to?(message, incl_private = false) # rubocop:disable Style/OptionalBooleanParameter -- Ruby's signature
        __mock_proxy.null_object? || super
      end

      # Called by the space when it meets the double. One that outlived its example fails here.
      def __build_mock_proxy_unless_expired(order_group)
        ErrorGenerator.new(self).raise_expired_test_double_error if @__expired
        __build_mock_proxy(order_group)
      end

      def __disallow_further_usage!
        @__expired = true
      end

      # A frozen double could not be reset.
      def freeze
        RSpec.warn_with('WARNING: you attempted to freeze a test double. This is explicitly a no-op as ' \
                        'freezing doubles can lead to undesired behaviour when resetting tests.')
        self
      end

      private

      def method_missing(message, *args, &) # rubocop:disable Style/MissingRespondToMissing -- a double answers only what it was told to
        proxy = __mock_proxy
        proxy.record_message_received(message, *args, &)
        return __null_response_to(message) if proxy.null_object?

        visibility = proxy.visibility_for(message)
        if %i[private protected].include?(visibility)
          ErrorGenerator.new(self).raise_non_public_error(message, visibility)
        end

        # Array#flatten and friends probe for these and expect to be told no.
        raise NoMethodError if IMPLICIT_CONVERSIONS.include?(message)

        proxy.raise_unexpected_message_error(message, args)
      end

      def __null_response_to(message)
        case message
        when :to_int then 0
        when :to_a, :to_ary then nil
        when :to_h, :to_hash then {}
        when :to_str then to_s
        else self
        end
      end

      def __mock_proxy = Mocks.space.proxy_for(self)

      def __build_mock_proxy(order_group) = TestDoubleProxy.new(self, order_group)

      def initialize_copy(other)
        as_null_object if other.null_object?
        super
      end
    end

    # `double`
    class Double
      include TestDouble
    end

    # How a double introduces itself in messages, e.g. `#<InstanceDouble(User) "bob">`.
    module TestDoubleFormatter
      # The double could have been told to answer `instance_variable_get`.
      IVAR_GET = Object.instance_method(:instance_variable_get)
      private_constant :IVAR_GET

      class << self
        def format(double, unwrap = false) # rubocop:disable Style/OptionalBooleanParameter -- upstream's signature
          name = IVAR_GET.bind_call(double, :@name)
          text = "#{type_of(double)} #{name ? name.inspect : '(anonymous)'}"
          unwrap ? text : "#<#{text}>"
        end

        private

        def type_of(double)
          return 'Double' if double.instance_of?(Double) || !(VerifyingDouble === double)

          type = case double
                 when InstanceVerifyingDouble then 'InstanceDouble'
                 when ClassVerifyingDouble then 'ClassDouble'
                 when ObjectVerifyingDouble then 'ObjectDouble'
                 else 'Double'
                 end
          "#{type}(#{IVAR_GET.bind_call(double, :@doubled_module).description})"
        end
      end
    end
  end
end
