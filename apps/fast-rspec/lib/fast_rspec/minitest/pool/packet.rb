# frozen_string_literal: true

module FastRspec
  module MinitestPool
    # Results on their way to the parent. One odd object in a result must not cost the others,
    # nor turn a failure into something else: whatever cannot make the trip is rebuilt from a
    # plain description, with the same outcome, message and backtrace.
    module Packet
      Description = Struct.new(:name, :klass, :assertions, :time, :source_location, :failures)

      # The instance variables of a result that passed and to which nobody has added anything.
      VARIABLES = 6

      module_function

      # `names` are those of the tests that the parent expects, and so need not be sent.
      def dump(results, unannounced, names)
        others = {}
        results.each_with_index { |result, index| others[index] = wrap(result) unless plain?(result) }
        plain = others.empty? ? results : results.reject.with_index { |_result, index| others.key?(index) }
        Marshal.dump([columns(plain, names), others, unannounced])
      end

      def load(packet, names)
        columns, others, unannounced = Marshal.load(packet) # rubocop:disable Security/MarshalLoad -- from our own worker
        results = plain_results(names, columns)
        others.each { |index, item| results.insert(index, unwrap(*item)) }
        [results, unannounced.to_set]
      end

      # Whether it is as Result.from makes them, so that the `columns` say all there is to say about it.
      def plain?(result)
        result.instance_of?(::Minitest::Result) && result.failures.empty? && result.time.instance_of?(Float) &&
          result.assertions.instance_of?(Integer) && place?(result.source_location) &&
          result.instance_variables.size == VARIABLES && result.singleton_methods.empty?
      end

      def place?(location) = location in [String, Integer]

      # Nearly all results are plain. Sent as objects they cost both sides two to three times as much.
      def columns(results, expected)
        names = results.map(&:name)
        files, lines = results.map(&:source_location).transpose
        [(names unless names == expected), results.map(&:klass), results.map(&:assertions),
         results.map(&:time).pack('E*'), files, lines]
      end

      def plain_results(expected, columns)
        names, klasses, assertions, times, files, lines = columns
        times = times.unpack('E*')
        (names || expected.map(&:dup)).each_with_index.map do |name, index|
          ::Minitest::Result.new(name).tap do |result|
            result.klass = klasses[index]
            result.assertions = assertions[index]
            result.time = times[index]
            result.source_location = [files[index], lines[index]]
          end
        end
      end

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
