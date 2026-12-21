# frozen_string_literal: true

module Minitest
  # Where minitest 6 differs from 5: expecting nil needs assert_nil, a message proc replaces the
  # default text, and the operator family first checks that the receiver has the method.
  module Assertions
    def assert_empty(obj, msg = nil)
      assert_respond_to(obj, :empty?, include_all: true)
      __verify(obj.empty?, msg) { "Expected #{mu_pp(obj)} to be empty" }
    end

    def assert_equal(exp, act, msg = nil)
      __reject_nil_expectation(exp)
      __verify(exp == act, msg, nil) { diff(exp, act) }
    end

    def assert_includes(collection, obj, msg = nil)
      assert_respond_to(collection, :include?)
      __verify(collection.include?(obj), msg) { "Expected #{mu_pp(collection)} to include #{mu_pp(obj)}" }
    end

    def assert_nil(obj, msg = nil)
      __verify(__really_nil?(obj), msg) { "Expected #{mu_pp(obj)} to be nil" }
    end

    def assert_operator(left, operator, right = UNDEFINED, msg = nil)
      return assert_predicate(left, operator, msg) if UNDEFINED.equal?(right)

      assert_respond_to(left, operator)
      __verify(left.__send__(operator, right), msg) { "Expected #{mu_pp(left)} to be #{operator} #{mu_pp(right)}" }
    end

    def assert_predicate(obj, predicate, msg = nil)
      assert_respond_to(obj, predicate, include_all: true)
      __verify(obj.__send__(predicate), msg) { "Expected #{mu_pp(obj)} to be #{predicate}" }
    end

    def assert_same(exp, act, msg = nil)
      __reject_nil_expectation(exp)
      __verify(exp.equal?(act), msg) { "Expected #{__identify(act)} to be the same as #{__identify(exp)}" }
    end

    def message(msg = nil, ending = '.', &)
      return msg if msg.is_a?(Proc)

      proc do
        prefix = "#{msg}.\n" unless msg.nil? || msg.to_s.empty?
        "#{prefix}#{yield}#{ending}"
      end
    end

    def refute_empty(obj, msg = nil)
      assert_respond_to(obj, :empty?, include_all: true)
      __verify(!obj.empty?, msg) { "Expected #{mu_pp(obj)} to not be empty" }
    end

    def refute_includes(collection, obj, msg = nil)
      assert_respond_to(collection, :include?)
      __verify(!collection.include?(obj), msg) { "Expected #{mu_pp(collection)} to not include #{mu_pp(obj)}" }
    end

    def refute_match(matcher, obj, msg = nil)
      matcher = Regexp.new(Regexp.escape(matcher)) if matcher.is_a?(String)
      assert_respond_to(matcher, :=~)
      matched = matcher =~ obj
      __verify(!matched, msg) { "Expected #{mu_pp(matcher)} to not match #{mu_pp(obj)}" }
    end

    def refute_nil(obj, msg = nil)
      __verify(!__really_nil?(obj), msg) { "Expected #{mu_pp(obj)} to not be nil" }
    end

    def refute_operator(left, operator, right = UNDEFINED, msg = nil)
      return refute_predicate(left, operator, msg) if UNDEFINED.equal?(right)

      assert_respond_to(left, operator)
      __verify(!left.__send__(operator, right), msg) { "Expected #{mu_pp(left)} to not be #{operator} #{mu_pp(right)}" }
    end

    def refute_predicate(obj, predicate, msg = nil)
      assert_respond_to(obj, predicate, include_all: true)
      __verify(!obj.__send__(predicate), msg) { "Expected #{mu_pp(obj)} to not be #{predicate}" }
    end

    private

    def __reject_nil_expectation(exp)
      refute_nil(exp, message { 'Use assert_nil if expecting nil' }) if __really_nil?(exp)
    end

    # Asks nil, not the object: a proxy or null object may answer nil? as it pleases.
    def __really_nil?(obj) = nil == obj # rubocop:disable Style/YodaCondition
  end
end
