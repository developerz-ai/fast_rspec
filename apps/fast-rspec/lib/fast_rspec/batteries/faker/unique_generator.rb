# frozen_string_literal: true

module Faker
  # `Faker::Name.unique`: forwards to a generator until it returns something new. What was seen
  # is kept per thread, under upstream's thread keys.
  class UniqueGenerator
    class RetryLimitExceeded < StandardError; end

    class << self
      # The generators to forget about in `clear`.
      def marked_unique = Thread.current[:faker_unique_generator_marked_unique] ||= Set.new

      def clear
        marked_unique.each(&:clear)
        marked_unique.clear
      end
    end

    def initialize(generator, max_retries)
      @generator = generator
      @max_retries = max_retries
    end

    def method_missing(name, *arguments)
      self.class.marked_unique.add(self)
      seen = previous_results[[name, arguments]]

      @max_retries.times do
        result = @generator.public_send(name, *arguments)
        return result if seen.add?(result)
      end

      raise RetryLimitExceeded, "Retry limit exceeded for #{name}"
    end
    ruby2_keywords(:method_missing)

    def respond_to_missing?(method_name, include_private = false)
      method_name.to_s.start_with?('faker_') || super
    end

    def previous_results
      all = Thread.current[:faker_unique_generator_previous_results] ||= {}
      all[@generator] ||= Hash.new { |results, call| results[call] = Set.new }
    end

    def clear = previous_results.clear

    # Marks values as seen, so the generator never returns them.
    def exclude(name, arguments, values) = previous_results[[name, arguments]].merge(values || [])
  end
end
