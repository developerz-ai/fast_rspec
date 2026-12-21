# frozen_string_literal: true

require_relative 'assertions/diff'
require_relative 'assertions/capture'
require_relative 'assertions/refutations'

module Minitest
  # Usable in any object with an `assertions` counter. Every assertion returns something truthy
  # and takes an optional message: a string to put before the default one, or a proc.
  module Assertions
    UNDEFINED = Object.new
    def UNDEFINED.inspect = 'UNDEFINED'

    def assert(test, msg = nil)
      self.assertions += 1
      return true if test

      msg ||= "Expected #{mu_pp(test)} to be truthy."
      raise Assertion, msg.is_a?(Proc) ? msg.call : msg
    end

    def assert_in_delta(exp, act, delta = 0.001, msg = nil)
      distance = (exp - act).abs
      __verify(delta >= distance, msg) { "Expected |#{exp} - #{act}| (#{distance}) to be <= #{delta}" }
    end

    def assert_in_epsilon(exp, act, epsilon = 0.001, msg = nil)
      assert_in_delta(exp, act, [exp.abs, act.abs].min * epsilon, msg)
    end

    def assert_instance_of(cls, obj, msg = nil)
      __verify(obj.instance_of?(cls), msg) { "Expected #{mu_pp(obj)} to be an instance of #{cls}, not #{obj.class}" }
    end

    def assert_kind_of(cls, obj, msg = nil)
      __verify(obj.is_a?(cls), msg) { "Expected #{mu_pp(obj)} to be a kind of #{cls}, not #{obj.class}" }
    end

    # Returns the MatchData.
    def assert_match(matcher, obj, msg = nil)
      assert_respond_to(matcher, :=~)
      matcher = Regexp.new(Regexp.escape(matcher)) if matcher.is_a?(String)
      __verify(matcher =~ obj, msg) { "Expected #{mu_pp(matcher)} to match #{mu_pp(obj)}" }
      Regexp.last_match
    end

    def assert_path_exists(path, msg = nil)
      __verify(File.exist?(path), msg) { "Expected path '#{path}' to exist" }
    end

    # The block holds a `value => pattern`.
    def assert_pattern
      flunk 'assert_pattern requires a block to capture errors.' unless block_given?

      yield
      pass
    rescue NoMatchingPatternError => e
      flunk e.message
    end

    # Returns the exception. Skips, failed assertions and signals pass through unless expected.
    def assert_raises(*exp)
      flunk 'assert_raises requires a block to capture errors.' unless block_given?

      prefix = "#{exp.pop}.\n" if exp.last.is_a?(String)
      exp << StandardError if exp.empty?
      __reject_non_modules(exp) unless Minitest.legacy_api?

      begin
        yield
      rescue *exp => e
        pass # counts the assertion
        return e
      rescue Assertion, SignalException, SystemExit
        raise
      rescue Exception => e # rubocop:disable Lint/RescueException -- all of them are the wrong one
        flunk(proc { exception_details(e, "#{prefix}#{mu_pp(exp)} exception expected, not") })
      end

      flunk "#{prefix}#{mu_pp(exp.one? ? exp.first : exp)} expected but nothing was raised."
    end

    def assert_respond_to(obj, meth, msg = nil, include_all: false)
      __verify(obj.respond_to?(meth, include_all), msg) do
        "Expected #{mu_pp(obj)} (#{obj.class}) to respond to ##{meth}"
      end
    end

    # Returns the thrown value.
    def assert_throws(sym, msg = nil)
      problem = "Expected #{mu_pp(sym)} to have been thrown"
      thrown = true
      value = catch(sym) do
        begin
          yield
        rescue ArgumentError => e
          raise unless e.message.include?('uncaught throw')

          problem += ", not #{e.message.split.last}"
        end
        thrown = false
        nil
      end

      assert(thrown, message(msg) { problem })
      value
    rescue Assertion
      raise
    rescue StandardError => e
      raise UnexpectedError, e
    end

    def exception_details(error, msg)
      [msg,
       "Class: <#{error.class}>",
       "Message: <#{error.message.inspect}>",
       '---Backtrace---',
       Minitest.filter_backtrace(error.backtrace),
       '---------------'].join("\n")
    end

    # Fails once the date has passed: a reminder to clean something up.
    def fail_after(year, month, day, msg)
      flunk msg if Time.now > Time.local(year, month, day)
    end

    def flunk(msg = nil) = assert(false, msg || 'Epic Fail!')

    def pass(_msg = nil) = assert(true)

    def skip(msg = nil, _ignored = nil)
      @skip = true
      raise Skip, msg || 'Skipped, no message given'
    end

    def skip_until(year, month, day, msg)
      skip msg if Time.now < Time.local(year, month, day)
      where = caller(1..1).first.rpartition(':in').reject(&:empty?).first
      warn "Stale skip_until #{msg.inspect} at #{where}"
    end

    def skipped? = defined?(@skip) && @skip

    # Overridden for tests that share the process with others.
    def _synchronize = yield

    private

    # Every private name here starts with __: test classes include this module, and have
    # helpers of their own.

    # `assert` whose default message costs a passing test nothing.
    def __verify(passed, msg, ending = '.')
      return assert(passed) if passed

      assert(false, message(msg, ending) { yield }) # rubocop:disable Style/ExplicitBlockArgument -- would allocate it
    end

    def __reject_non_modules(classes)
      return if classes.all?(Module)

      raise TypeError, "class or module required for rescue clause. Got #{classes.inspect}"
    end
  end
end

require_relative Minitest.legacy_api? ? 'assertions/legacy' : 'assertions/strict'
