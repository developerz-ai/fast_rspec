# frozen_string_literal: true

module Minitest
  # Where minitest 5 differs from 6: nil expectations only warn, message procs chain, and
  # the number of assertions a call counts for.
  module Assertions
    def assert_empty(obj, msg = nil)
      assert_respond_to(obj, :empty?)
      __verify(obj.empty?, msg) { "Expected #{mu_pp(obj)} to be empty" }
    end

    def assert_equal(exp, act, msg = nil)
      result = __verify(exp == act, msg, '') { diff(exp, act) }
      if nil == exp # rubocop:disable Style/YodaCondition -- exp may override nil?
        warn 'DEPRECATED: Use assert_nil if expecting nil. This will fail in Minitest 6.', uplevel: __caller_uplevel
      end
      result
    end

    def assert_includes(collection, obj, msg = nil)
      assert_respond_to(collection, :include?)
      __verify(collection.include?(obj), msg) { "Expected #{mu_pp(collection)} to include #{mu_pp(obj)}" }
    end

    def assert_nil(obj, msg = nil)
      __verify(obj.nil?, msg) { "Expected #{mu_pp(obj)} to be nil" }
    end

    def assert_operator(left, operator, right = UNDEFINED, msg = nil)
      return assert_predicate(left, operator, msg) if UNDEFINED.equal?(right)

      __verify(left.__send__(operator, right), msg) { "Expected #{mu_pp(left)} to be #{operator} #{mu_pp(right)}" }
    end

    def assert_predicate(obj, predicate, msg = nil)
      __verify(obj.__send__(predicate), msg) { "Expected #{mu_pp(obj)} to be #{predicate}" }
    end

    def assert_same(exp, act, msg = nil)
      __verify(exp.equal?(act), msg) { "Expected #{__identify(act)} to be the same as #{__identify(exp)}" }
    end

    def assert_send(receiver_and_call, msg = nil)
      warn 'DEPRECATED: assert_send.', uplevel: __caller_uplevel

      receiver, meth, *args = receiver_and_call
      __verify(receiver.__send__(meth, *args), msg) do
        "Expected #{mu_pp(receiver)}.#{meth}(*#{mu_pp(args)}) to return true"
      end
    end

    def message(msg = nil, ending = nil, &)
      proc do
        msg = msg.call.chomp('.') if msg.is_a?(Proc)
        prefix = "#{msg}.\n" unless msg.nil? || msg.to_s.empty?
        "#{prefix}#{yield}#{ending || '.'}"
      end
    end

    def refute_empty(obj, msg = nil)
      assert_respond_to(obj, :empty?)
      __verify(!obj.empty?, msg) { "Expected #{mu_pp(obj)} to not be empty" }
    end

    def refute_includes(collection, obj, msg = nil)
      assert_respond_to(collection, :include?)
      __verify(!collection.include?(obj), msg) { "Expected #{mu_pp(collection)} to not include #{mu_pp(obj)}" }
    end

    def refute_match(matcher, obj, msg = nil)
      assert_respond_to(matcher, :=~)
      matcher = Regexp.new(Regexp.escape(matcher)) if matcher.is_a?(String)
      matched = matcher =~ obj
      __verify(!matched, msg) { "Expected #{mu_pp(matcher)} to not match #{mu_pp(obj)}" }
    end

    def refute_nil(obj, msg = nil)
      __verify(!obj.nil?, msg) { "Expected #{mu_pp(obj)} to not be nil" }
    end

    def refute_operator(left, operator, right = UNDEFINED, msg = nil)
      return refute_predicate(left, operator, msg) if UNDEFINED.equal?(right)

      __verify(!left.__send__(operator, right), msg) { "Expected #{mu_pp(left)} to not be #{operator} #{mu_pp(right)}" }
    end

    def refute_predicate(obj, predicate, msg = nil)
      __verify(!obj.__send__(predicate), msg) { "Expected #{mu_pp(obj)} to not be #{predicate}" }
    end

    private

    # How far up the first frame of the suite is, for `warn uplevel:` in our caller.
    def __caller_uplevel
      frames = caller
      frames.index(Minitest.filter_backtrace(frames).first)
    end
  end
end
