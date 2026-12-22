# frozen_string_literal: true

require 'fast_rspec/rspec/support/version'
require 'fast_rspec/rspec/support/ruby_features'

module RSpec
  # What the rspec-* gems, and the many extensions written against them, share.
  module Support
    autoload :Differ,        'fast_rspec/rspec/support/differ'
    autoload :HunkGenerator, 'fast_rspec/rspec/support/hunk_generator'

    KERNEL_METHOD_METHOD = ::Kernel.instance_method(:method)
    DEFAULT_FAILURE_NOTIFIER = ->(failure, _opts) { raise failure }
    DEFAULT_WARNING_NOTIFIER = ->(warning) { ::Kernel.warn(warning) }

    module AllExceptionsExceptOnesWeMustNotRescue
      AVOID_RESCUING = [NoMemoryError, SignalException, Interrupt, SystemExit].freeze

      def self.===(exception) = AVOID_RESCUING.none? { |type| type === exception } # rubocop:disable Style/CaseEquality
    end

    class << self
      attr_writer :warning_notifier

      # Defines `require_rspec_<lib>(file)`; `loader` receives "<lib>/<file>".
      def define_optimized_require_for_rspec(lib, &)
        define_singleton_method(:"require_rspec_#{lib}") { |file| yield("#{lib}/#{file}") }
      end

      # Works on proxies, BasicObjects and objects that redefine `method`. An object's own
      # `method` is only believed when Kernel's finds nothing and it answers with a real Method.
      def method_handle_for(object, method_name)
        KERNEL_METHOD_METHOD.bind_call(object, method_name)
      rescue NameError => e
        handle = own_method_handle(object, method_name)
        raise e unless handle.is_a?(Method)

        handle
      end

      def class_of(object)
        object.class
      rescue NoMethodError
        singleton = class << object; self; end
        singleton.ancestors.find { |ancestor| !ancestor.equal?(singleton) }
      end

      # Thread variables rather than `Thread#[]`: every fiber of the thread sees the same data.
      def thread_local_data
        thread = Thread.current
        thread.thread_variable_get(:__rspec) || thread.thread_variable_set(:__rspec, {})
      end

      def failure_notifier=(callable)
        thread_local_data[:failure_notifier] = callable
      end

      def failure_notifier = thread_local_data[:failure_notifier] || DEFAULT_FAILURE_NOTIFIER

      def notify_failure(failure, options = {})
        failure_notifier.call(failure, options)
      end

      def with_failure_notifier(callable)
        previous = failure_notifier
        self.failure_notifier = callable
        yield
      ensure
        self.failure_notifier = previous
      end

      def warning_notifier = @warning_notifier ||= DEFAULT_WARNING_NOTIFIER

      private

      def own_method_handle(object, method_name)
        object.method(method_name)
      rescue AllExceptionsExceptOnesWeMustNotRescue
        nil
      end
    end

    # Upstream's test helpers (`rspec/support/spec/*`) are not ours; those come from wherever
    # the load path has them.
    define_optimized_require_for_rspec(:support) do |path|
      ours = "#{__dir__}/#{path}.rb"
      require File.exist?(ours) ? ours : "rspec/#{path}"
    end
  end
end
