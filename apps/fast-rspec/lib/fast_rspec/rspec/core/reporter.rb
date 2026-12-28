# frozen_string_literal: true

module RSpec
  module Core
    # Collects results and tells the formatters about them.
    class Reporter
      RSPEC_NOTIFICATIONS = Set.new(
        %i[
          close deprecation deprecation_summary dump_failures dump_pending dump_profile dump_summary
          example_failed example_group_finished example_group_started example_passed example_pending
          example_started message seed start start_dump stop example_finished
        ]
      )

      attr_reader :examples, :failed_examples, :pending_examples

      # @private
      # What went wrong outside of all examples, as it was reported.
      attr_reader :non_example_errors

      # @private
      def self.check_custom_event(event)
        return unless RSPEC_NOTIFICATIONS.include?(event)

        raise 'RSpec::Core::Reporter#publish is intended for sending custom events not internal RSpec ones, ' \
              'please rename your custom event.'
      end

      # @private
      def self.format_non_example_exception(exception, context_description)
        example = Example.new(AnonymousExampleGroup, context_description, {})
        Formatters::ExceptionPresenter.new(exception, example, indentation: 0).fully_formatted(nil)
      end

      def initialize(configuration)
        @configuration = configuration
        @listeners = {}
        @examples = []
        @failed_examples = []
        @pending_examples = []
        @duration = @start = @load_time = nil
        @non_example_errors = []
        @non_example_exception_count = 0 # upstream's, for formatters that look it up here
        @setup_default = nil
        @setup = false
        @profiler = nil
      end

      # `listener` receives each notification through a method of the same name.
      def register_listener(listener, *notifications)
        notifications.each do |notification|
          # A new array each time, as this may happen while the old one is being iterated.
          @listeners[notification.to_sym] = @listeners.fetch(notification.to_sym, []) | [listener]
        end
        true
      end

      # @private
      # Default formatters are chosen on the first notification: until then others may come.
      def prepare_default(loader, output_stream, deprecation_stream)
        @setup_default = -> { loader.setup_default(output_stream, deprecation_stream) }
      end

      # @private
      def registered_listeners(notification)
        @listeners.fetch(notification, []).dup
      end

      def report(expected_example_count)
        start(expected_example_count)
        begin
          yield self
        ensure
          finish
        end
      end

      # @private
      def exit_early(exit_code)
        report(0) { exit_code }
      end

      # @private
      def start(expected_example_count, time = Core::Time.now)
        @start = time
        @load_time = (@start - @configuration.start_time).to_f
        notify_seed
        notify :start, Notifications::StartNotification.new(expected_example_count, @load_time)
      end

      def message(message)
        notify :message, Notifications::MessageNotification.new(message)
      end

      # Sends a custom event to the formatters registered for it.
      def publish(event, options = {})
        Reporter.check_custom_event(event)
        notify event, Notifications::CustomNotification.for(options)
      end

      # @private
      def example_group_started(group) = notify_group(:example_group_started, group)

      # @private
      def example_group_finished(group) = notify_group(:example_group_finished, group)

      # @private
      def example_started(example)
        @examples << example
        notify_example(:example_started, example)
      end

      # @private
      def example_finished(example) = notify_example(:example_finished, example)

      # @private
      def example_passed(example) = notify_example(:example_passed, example)

      # @private
      def example_failed(example)
        @failed_examples << example
        notify_example(:example_failed, example)
      end

      # @private
      def example_pending(example)
        @pending_examples << example
        notify_example(:example_pending, example)
      end

      # @private
      def deprecation(hash)
        notify :deprecation, Notifications::DeprecationNotification.from_hash(hash)
      end

      # @private
      # For errors in spec files and in suite and context hooks.
      def notify_non_example_exception(exception, context_description)
        non_example_error(Reporter.format_non_example_exception(exception, context_description))
      end

      # @private
      def non_example_error(formatted)
        @configuration.world.non_example_failure = true
        @non_example_errors << formatted
        @non_example_exception_count += 1
        message formatted
      end

      # @private
      # The time a group took in a worker, for the profile.
      def example_group_ran(group, seconds)
        ensure_listeners_ready
        @profiler.example_groups[group][:total_time] = seconds if @configuration.profile_examples?
      end

      # @private
      # Puts the examples in the order of these numbers, for everything that is told at the end.
      def sort_examples(positions)
        [@examples, @failed_examples, @pending_examples].each do |list|
          list.sort_by!.with_index { |example, index| [positions.fetch(example), index] }
        end
      end

      # @private
      def finish
        close_after do
          results = Notifications::ExamplesNotification.new(self)
          stop(results)
          notify :start_dump, Notifications::NullNotification
          notify :dump_pending, results
          notify :dump_failures, results
          notify :deprecation_summary, Notifications::NullNotification
          notify_profile unless mute_profile_output?
          notify_summary
          notify_seed
        end
      end

      # @private
      def close_after
        yield
      ensure
        close
      end

      # @private
      def stop(notification)
        @duration = (Core::Time.now - @start).to_f if @start
        notify :stop, notification
      end

      # @private
      def notify(event, notification)
        ensure_listeners_ready
        @listeners[event]&.each { |listener| listener.__send__(event, notification) }
      end

      # @private
      def abort_with(msg, exit_status)
        message(msg)
        close
        exit!(exit_status)
      end

      # @private
      def fail_fast_limit_met?
        limit = @configuration.fail_fast
        return false unless limit

        @failed_examples.size >= (limit == true ? 1 : limit)
      end

      private

      def ensure_listeners_ready
        return if @setup

        @setup_default&.call
        @profiler = Profiler.new
        register_listener(@profiler, *Profiler::NOTIFICATIONS) if @configuration.profile_examples?
        @setup = true
      end

      # Runs several times per example, so nothing is built for events nobody listens to.
      def notify_example(event, example)
        ensure_listeners_ready unless @setup
        notify(event, Notifications::ExampleNotification.for(example)) if @listeners.key?(event)
      end

      def notify_group(event, group)
        return if group.descendant_filtered_examples.empty?

        notify event, Notifications::GroupNotification.new(group)
      end

      def notify_seed
        used = @configuration.seed && @configuration.seed_used?
        notify :seed, Notifications::SeedNotification.new(@configuration.seed, used)
      end

      def notify_profile
        notify :dump_profile, Notifications::ProfileNotification.new(
          @duration, @examples, @configuration.profile_examples, @profiler.example_groups
        )
      end

      def notify_summary
        notify :dump_summary, Notifications::SummaryNotification.new(
          @duration, @examples, @failed_examples, @pending_examples, @load_time, @non_example_errors.size
        )
      end

      def close
        notify :close, Notifications::NullNotification
      end

      def mute_profile_output?
        !@configuration.profile_examples? || fail_fast_limit_met?
      end
    end

    # Used when a group is run by hand, without anyone to report to.
    class NullReporter
      class << self
        private

        def method_missing(*); end

        def respond_to_missing?(*) = true
      end
    end
  end
end
