# frozen_string_literal: true

require_relative '../minitest' unless defined?(Minitest::Runnable)
require_relative 'assertions'

module Minitest
  # Subclass it; every public `test_*` method is a test and runs in its own instance.
  class Test < Runnable
    include Reportable
    include Assertions
    include Guard
    extend Guard

    # Not frozen, and read on every run: gems add to them, minitest-proveit its check for one.
    # rubocop:disable Style/MutableConstant
    PASSTHROUGH_EXCEPTIONS = [NoMemoryError, SignalException, SystemExit]
    SETUP_METHODS = %w[before_setup setup after_setup]
    TEARDOWN_METHODS = %w[before_teardown teardown after_teardown]
    # rubocop:enable Style/MutableConstant

    # As long as nobody has added to them, the methods are called by name and not through the lists. That saves
    # a seventh of all there is to do for a small test.
    USUAL_SETUP = SETUP_METHODS.dup.freeze
    USUAL_TEARDOWN = TEARDOWN_METHODS.dup.freeze
    private_constant :USUAL_SETUP, :USUAL_TEARDOWN

    # `setup` and `teardown` belong to the suite; the before_/after_ pairs to libraries, which
    # must call super.
    module LifecycleHooks
      (SETUP_METHODS + TEARDOWN_METHODS).each { |name| define_method(name) { nil } }
    end
    include LifecycleHooks

    # Guards $stdout and $stderr, which `capture_io` swaps, when tests run on threads.
    @io_lock = Mutex.new

    class << self
      attr_accessor :io_lock

      # Runs this class's tests in alphabetical order.
      def i_suck_and_my_tests_are_order_dependent!
        singleton_class.class_eval do
          %i[run_order test_order].each do |name|
            undef_method(name) if method_defined?(name)
            define_method(name) { :alpha }
          end
        end
      end

      def make_my_diffs_pretty!
        require 'pp'
        define_method(:mu_pp, &:pretty_inspect)
      end

      # Declares the tests of this class and its subclasses thread-safe.
      def parallelize_me!
        @__independent = true
        return unless Minitest.parallel_executor

        include Parallel::Test
        extend Parallel::Test::ClassMethods
      end

      # Whether `parallelize_me!` was called for it, also on a single core, where that has no effect. Machines
      # that divide a suite may not come to different answers.
      def __independent? = @__independent || (equal?(Test) ? false : superclass.__independent?)

      # The class itself runs nothing; its subclasses do.
      def abstract_test_case!(klass = self)
        extend(Module.new { define_method(:run) { |*args| super(*args) unless equal?(klass) } })
      end

      def runnable_methods
        names = methods_matching(/^test_/).sort
        case (order = run_order)
        when :random, :parallel
          srand(Minitest.seed)
          names.shuffle
        when :alpha, :sorted then names
        else raise "Unknown test_order: #{order.inspect}"
        end
      end
    end

    def class_name = self.class.name

    def run
      time_it do
        capture_exceptions do
          __run_setup
          __send__(name)
        end
        __run_teardown
      end
      Result.from(self)
    end

    def capture_exceptions
      yield
    rescue *PASSTHROUGH_EXCEPTIONS
      raise
    rescue Assertion => e
      failures << e
    rescue Exception => e # rubocop:disable Lint/RescueException -- any of them is the test's failure
      failures << UnexpectedError.new(sanitize_exception(e))
    end

    # Results cross process boundaries, so an exception that cannot be marshalled is replaced:
    # by a bare one of its class if possible, else by a RuntimeError that names it.
    def sanitize_exception(error)
      Marshal.dump(error)
      error
    rescue StandardError
      neuter_exception(error)
    end

    def neuter_exception(error)
      new_exception(error.class, error.message.dup, error.backtrace)
    rescue StandardError
      message = "Neutered Exception #{error.class}: #{error.message}"
      new_exception(RuntimeError, message, error.backtrace, true)
    end

    def new_exception(klass, message, backtrace, strip = false) # rubocop:disable Style/OptionalBooleanParameter
      copy = klass.new(message)
      copy.set_backtrace(backtrace)
      copy.instance_variables.each { |name| copy.remove_instance_variable(name) } if strip
      Marshal.dump(copy) # raises if this one is no better
      copy
    end

    private

    def __run_setup
      return SETUP_METHODS.each { |hook| __send__(hook) } unless SETUP_METHODS == USUAL_SETUP

      before_setup
      setup
      after_setup
    end

    # Each on its own: one that raises must not cost the others.
    def __run_teardown
      unless TEARDOWN_METHODS == USUAL_TEARDOWN
        return TEARDOWN_METHODS.each { |hook| capture_exceptions { __send__(hook) } }
      end

      capture_exceptions { before_teardown }
      capture_exceptions { teardown }
      capture_exceptions { after_teardown }
    end
  end
end

require_relative 'unit' if Minitest.legacy_api? && ENV['MT_COMPAT']
