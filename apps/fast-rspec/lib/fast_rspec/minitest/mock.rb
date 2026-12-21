# frozen_string_literal: true

require_relative 'stub'

class MockExpectationError < StandardError; end

module Minitest # rubocop:disable Style/OneClassPerFile -- the error is top-level upstream too
  # An object that answers exactly the calls it was told to expect, in order:
  #
  #   mock = Minitest::Mock.new
  #   mock.expect :charge, true, [100], currency: 'EUR'
  #   shop.checkout(mock)
  #   assert_mock mock
  class Mock
    # A call that was expected or made. Expected values match with === or ==.
    Call = Struct.new(:retval, :args, :kwargs, :block) do
      def describe(name)
        list = [args.inspect[1..-2], (kwargs.inspect[1..-2] unless kwargs.nil? || kwargs.empty?)]
        "#{name}(#{list.compact.reject(&:empty?).join(', ')}) => #{retval.inspect}"
      end
    end

    # Object methods a mock keeps, because Ruby and test output rely on them. Still mockable.
    KEPT = %i[=== class inspect instance_eval instance_variables object_id public_send
              respond_to_missing? send to_s].freeze

    alias __respond_to? respond_to?

    instance_methods.each { |name| undef_method(name) unless KEPT.include?(name) || name.start_with?('__') }
    # The debugger defines this on every object it watches.
    kept = defined?(::DEBUGGER__) ? [*KEPT, :singleton_method_added] : KEPT

    verbose = $VERBOSE
    $VERBOSE = nil # Ruby warns about redefining object_id and friends
    kept.each do |name|
      define_method(name) do |*args, **kwargs, &block|
        @expected_calls.key?(name) ? method_missing(name, *args, **kwargs, &block) : super(*args, **kwargs, &block)
      end
    end
    $VERBOSE = verbose

    # Unexpected calls go to +delegator+, if there is one.
    def initialize(delegator = nil)
      @delegator = delegator
      @expected_calls = {}
      @actual_calls = {}
    end

    # Expects one call. With a block, the block judges the arguments instead.
    def expect(name, retval, args = [], **kwargs, &block)
      name = name.to_sym
      if block
        raise ArgumentError, 'args ignored when block given' unless args.empty?
        raise ArgumentError, 'kwargs ignored when block given' unless kwargs.empty?

        args = kwargs = nil
      else
        raise ArgumentError, 'args must be an array' unless args.is_a?(Array)

        args, kwargs = __hash_as_keywords(args, kwargs) if ENV['MT_KWARGS_HACK']
      end
      (@expected_calls[name] ||= []) << Call.new(retval, args, kwargs, block)
      self
    end

    # Raises unless every expected call was made.
    def verify
      @expected_calls.each do |name, expected|
        actual = @actual_calls[name]
        made = actual.to_a.size
        next if made >= expected.size

        got = ", got [#{actual.map { |call| call.describe(name) }.join(', ')}]" if actual
        raise MockExpectationError, "Expected #{expected[made].describe(name)}#{got}"
      end
      true
    end

    def method_missing(name, *args, **kwargs, &) # rubocop:disable Style/MissingRespondToMissing -- respond_to? below
      return __delegate(name, args, kwargs, &) unless @expected_calls.key?(name)

      actual = (@actual_calls[name] ||= [])
      expected = @expected_calls[name][actual.size]
      unless expected
        raise MockExpectationError,
              "No more expects available for #{name.inspect}: #{args.inspect} #{kwargs.inspect}"
      end

      if expected.block
        actual << expected
        __check_block(name, expected.block, args, kwargs, &)
      else
        actual << __check_arguments(name, expected, args, kwargs)
      end
      expected.retval
    end

    def respond_to?(name, include_private = false) # rubocop:disable Style/OptionalBooleanParameter
      return true if @expected_calls.key?(name.to_sym)
      return true if @delegator && @delegator.respond_to?(name, include_private) # rubocop:disable Style/SafeNavigation

      __respond_to?(name, include_private)
    end

    private

    def __delegate(name, args, kwargs, &)
      if @delegator && @delegator.respond_to?(name) # rubocop:disable Style/SafeNavigation -- it may be a blank slate
        return @delegator.public_send(name, *args, **kwargs, &)
      end

      raise NoMethodError,
            "unmocked method #{name.inspect}, expected one of #{@expected_calls.keys.sort_by(&:to_s).inspect}"
    end

    def __check_block(name, block, args, kwargs, &)
      return if block.call(*args, **kwargs, &)

      __reject(name, "failed block w/ #{args.inspect} #{kwargs.inspect}")
    end

    def __check_arguments(name, expected, args, kwargs)
      # `Hash` as the expected keywords, under MT_KWARGS_HACK, accepts any.
      wanted = expected.kwargs == Hash ? kwargs.transform_values { Object } : expected.kwargs
      __check_sizes(name, expected.args, wanted, args, kwargs)

      pairs = expected.args.zip(args)
      __reject(name, "called with unexpected arguments #{args.inspect}") unless __match?(pairs)
      keyword_pairs = __check_keywords(name, wanted, kwargs)

      Call.new(expected.retval, pairs.map { |pair| __recorded(*pair) },
               keyword_pairs.transform_values { |pair| __recorded(*pair) })
    end

    def __check_keywords(name, wanted, given)
      unless wanted.keys.sort == given.keys.sort
        __reject(name, "called with unexpected keywords #{wanted.keys.inspect} vs #{given.keys.inspect}")
      end

      pairs = wanted.to_h { |key, value| [key, [value, given[key]]] }
      return pairs if __match?(pairs.values)

      __reject(name, "called with unexpected keyword arguments #{wanted.inspect} vs #{given.inspect}")
    end

    def __check_sizes(name, wanted_args, wanted_kwargs, args, kwargs)
      if wanted_args.size != args.size
        raise ArgumentError,
              "mocked method #{name.inspect} expects #{wanted_args.size} arguments, got #{args.inspect}"
      end
      return if wanted_kwargs.size == kwargs.size

      raise ArgumentError, "mocked method #{name.inspect} expects #{wanted_kwargs.size} " \
                           "keyword arguments, got #{kwargs.inspect}"
    end

    # rubocop:disable Style/CaseEquality -- how expectations are defined to match
    def __match?(pairs) = pairs.all? { |wanted, given| wanted === given || wanted == given }

    # What verify shows for a call that was made: the expectation it satisfied.
    def __recorded(wanted, given) = wanted === given ? wanted : given
    # rubocop:enable Style/CaseEquality

    def __reject(name, problem)
      raise MockExpectationError, "mocked method #{name.inspect} #{problem}"
    end

    # MT_KWARGS_HACK: a trailing hash in args stands for keywords, as before Ruby 3.
    def __hash_as_keywords(args, kwargs)
      last = args.last
      return [args, kwargs] unless last.is_a?(Hash) || last == Hash
      return [args[0...-1], last] if kwargs.empty?

      warn "Using MT_KWARGS_HACK yet passing kwargs. From #{caller(2..2).first}"
      [args, kwargs]
    end
  end

  module Assertions
    def assert_mock(mock, msg = nil)
      assert mock.verify
    rescue MockExpectationError => e
      flunk(message(msg) { e.message })
    end
  end

  module Expectations
    infect_an_assertion :assert_mock, :must_verify, :unary if defined?(Minitest::Spec)
  end
end
