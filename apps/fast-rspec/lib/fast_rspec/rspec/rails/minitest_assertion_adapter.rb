# frozen_string_literal: true

module RSpec
  module Rails
    # `assert_*`, `refute_*` and `flunk` in every example. They run on an object of their own, so
    # Minitest's other methods (`message`, `diff`, `skip`) cannot shadow a `let` or RSpec itself.
    module MinitestAssertionAdapter
      class AssertionDelegator
        include Assertions
        include MinitestCounters
      end

      def self.assertion_method_names = Assertions.public_instance_methods.grep(/\A(assert|flunk|refute)/)

      assertion_method_names.each do |name|
        define_method(name) { |*args, **options, &block| assertion_delegator.__send__(name, *args, **options, &block) }
      end

      def assertion_delegator
        @assertion_delegator ||= AssertionDelegator.new
      end
    end

    # Upstream's older name for it.
    TestUnitAssertionAdapter = MinitestAssertionAdapter
  end
end
