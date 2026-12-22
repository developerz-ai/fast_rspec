# frozen_string_literal: true

module FastRspec
  module MinitestPool
    # Results on their way to the parent. One odd object in a result must not cost the others,
    # nor turn a failure into something else: whatever cannot make the trip is rebuilt from a
    # plain description, with the same outcome, message and backtrace.
    module Packet
      Description = Struct.new(:name, :klass, :assertions, :time, :source_location, :failures)

      module_function

      def dump(results, unannounced)
        Marshal.dump([results.map { |result| plain?(result) ? result : wrap(result) }, unannounced])
      rescue StandardError
        Marshal.dump([results.map { |result| wrap(result) }, unannounced])
      end

      def load(packet)
        items, unannounced = Marshal.load(packet) # rubocop:disable Security/MarshalLoad -- from our own worker
        [items.map { |item| item.is_a?(Array) ? unwrap(*item) : item }, unannounced.to_set]
      end

      def plain?(result) = result.passed? && !result.metadata?

      # Two copies: the parent may not know a class that the test itself defined.
      def wrap(result)
        [begin
          Marshal.dump(result)
        rescue StandardError
          nil
        end, describe(result)]
      end

      def unwrap(bytes, description)
        bytes ? Marshal.load(bytes) : rebuild(description) # rubocop:disable Security/MarshalLoad -- as above
      rescue ArgumentError, NameError, TypeError
        rebuild(description)
      end

      def describe(result)
        failures = result.failures.map do |failure|
          error = failure.error
          [failure.result_label, failure.class.name, error.class.to_s, error.message.to_s, failure.backtrace]
        end
        Description.new(result.name, result.klass, result.assertions, result.time, result.source_location, failures)
      end

      def rebuild(description)
        ::Minitest::Result.new(description.name).tap do |result|
          result.klass = description.klass
          result.assertions = description.assertions
          result.time = description.time
          result.source_location = description.source_location
          result.failures = description.failures.map { |failure| rebuild_failure(*failure) }
        end
      end

      def rebuild_failure(label, name, error_name, message, backtrace)
        base = { 'Skipped' => ::Minitest::Skip, 'Warning' => ::Minitest::UnexpectedWarning }
               .fetch(label, ::Minitest::Assertion)
        return raised(base.name == name ? base : stand_in(base, name), message, backtrace) unless label == 'Error'

        ::Minitest::UnexpectedError.new(raised(stand_in(StandardError, error_name), message, backtrace))
      end

      def raised(klass, message, backtrace) = klass.new(message).tap { |error| error.set_backtrace(backtrace) }

      # The real class is unknown here, or its instances cannot be rebuilt; reports show the name.
      def stand_in(base, name)
        Class.new(base) do
          define_singleton_method(:name) { name }
          define_singleton_method(:to_s) { name }
          define_singleton_method(:inspect) { name }
        end
      end
    end
  end
end
