# frozen_string_literal: true

module Minitest
  module Assertions
    def refute(test, msg = nil)
      msg ||= message { "Expected #{mu_pp(test)} to not be truthy" }
      assert(!test, msg)
    end

    def refute_equal(exp, act, msg = nil)
      equal = exp == act # not `!=`, which may be defined to mean something else
      __verify(!equal, msg) { "Expected #{mu_pp(act)} to not be equal to #{mu_pp(exp)}" }
    end

    def refute_in_delta(exp, act, delta = 0.001, msg = nil)
      distance = (exp - act).abs
      close = delta >= distance # not `<`: a NaN is neither
      __verify(!close, msg) { "Expected |#{exp} - #{act}| (#{distance}) to not be <= #{delta}" }
    end

    def refute_in_epsilon(exp, act, epsilon = 0.001, msg = nil)
      refute_in_delta(exp, act, [exp.abs, act.abs].min * epsilon, msg)
    end

    def refute_instance_of(cls, obj, msg = nil)
      __verify(!obj.instance_of?(cls), msg) { "Expected #{mu_pp(obj)} to not be an instance of #{cls}" }
    end

    def refute_kind_of(cls, obj, msg = nil)
      __verify(!obj.is_a?(cls), msg) { "Expected #{mu_pp(obj)} to not be a kind of #{cls}" }
    end

    def refute_path_exists(path, msg = nil)
      __verify(!File.exist?(path), msg) { "Expected path '#{path}' to not exist" }
    end

    def refute_pattern
      flunk 'refute_pattern requires a block to capture errors.' unless block_given?

      yield
      flunk 'NoMatchingPatternError expected, but nothing was raised.'
    rescue NoMatchingPatternError
      pass
    end

    def refute_respond_to(obj, meth, msg = nil, include_all: false)
      __verify(!obj.respond_to?(meth, include_all), msg) { "Expected #{mu_pp(obj)} to not respond to #{meth}" }
    end

    def refute_same(exp, act, msg = nil)
      __verify(!exp.equal?(act), msg) { "Expected #{__identify(act)} to not be the same as #{__identify(exp)}" }
    end

    private

    def __identify(obj) = "#{mu_pp(obj)} (oid=#{obj.object_id})"
  end
end
