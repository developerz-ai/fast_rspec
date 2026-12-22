# frozen_string_literal: true

module FastRspec
  module Runner
    # The units, by index, that no worker has been given yet, and how much work they are. They go
    # out in the order of a serial run. One is brought forward if it would hold up the end of the
    # run, or because it is `urgent`, but a worker that has run it gets only later ones from then
    # on: so in no process does a unit run before one that a serial run has before it.
    class WorkQueue
      # Tests in the queue.
      attr_reader :tests

      # `indexes` in ascending order.
      def initialize(scheduler, indexes, workers, urgent: [])
        @scheduler = scheduler
        @workers = workers
        @indexes = indexes.dup
        @urgent = urgent.dup
        @retries = []
        @seconds = @cost = 0.0
        @tests = @unmeasured = 0
        @indexes.each { |index| count(index, 1) }
        @longest = longest_first
      end

      def empty? = size.zero?
      def size = @indexes.size + @retries.size

      # The next unit for a worker whose last one was `last`, -1 if it has run none. Nil if it has
      # come too far for all there are. The block tells whether there is another worker for the
      # units that this one would leave behind.
      def next_after(last, &)
        return @retries.first if last.negative? && @retries.any?
        return if @indexes.empty? || last > @indexes.last

        brought_forward(last, &) || (open_to?(last) ? @indexes.first : @indexes.bsearch { |index| index > last })
      end

      # Whether a worker whose last unit was `last` can take everything there is.
      def open_to?(last) = last < (@indexes.first || 0)

      def take(index)
        count(index, -1)
        return if @retries.delete(index)

        # Nearly always the first, and only `shift` leaves the others where they are.
        index == @indexes.first ? @indexes.shift : @indexes.delete_at(@indexes.bsearch_index { |other| other >= index })
        @urgent.delete(index)
      end

      def put_back(indexes)
        indexes.each { |index| count(index, 1) }
        @indexes.concat(indexes).sort!
        @longest = longest_first
      end

      # For the first worker that has not run anything.
      def retry(index)
        count(index, 1)
        @retries << index
      end

      # Whether it is a guess for some units how long they take.
      def guesswork? = @unmeasured.positive?

      # What is left to do. `pace` is how long a test takes that has never been measured.
      def seconds(pace) = guesswork? ? @seconds + (@unmeasured * pace) : @seconds

      private

      def brought_forward(last)
        index = @urgent.find { |urgent| urgent > last } || long(last)
        index if index && (index == @indexes.first || yield)
      end

      # One that takes as long as all workers together would need for what is left.
      def long(last)
        @longest.shift until waiting?(@longest.first)
        share = @cost / @workers
        @longest.take_while { |index| @scheduler.cost(index) >= share }
                .find { |index| index > last && waiting?(index) }
      end

      def waiting?(index) = index == @indexes.first || @indexes.bsearch { |other| other >= index } == index

      def longest_first = @indexes.sort_by { |index| [-@scheduler.cost(index), index] }

      def count(index, sign)
        seconds = @scheduler.seconds(index)
        tests = @scheduler.tests(index)
        @cost += sign * @scheduler.cost(index)
        @tests += sign * tests
        seconds ? @seconds += sign * seconds : @unmeasured += sign * tests
      end
    end
  end
end
