# frozen_string_literal: true

module FastRspec
  module Runner
    # The units, by index, that no worker has been given yet, and how much work they are. They go
    # out in the order of a serial run. One is brought forward if it would hold up the end of the
    # run, or because it is `urgent`, but a worker that has run it gets only later ones from then
    # on: so in no process does a unit run before one that a serial run has before it.
    class WorkQueue
      # A unit that takes at least this part of a worker's fair share is brought forward earlier than it has to be,
      # by up to half of what it takes: estimates are often wrong, and what is left for the end then is short. But
      # its worker has then come too far in the order for much of what is left, and another one starts in its
      # place. So the time that this takes is not part of the head start.
      LONG = 1 / 8r

      # For a unit that takes so many times as long as it takes to start a worker, one that has come too far for it
      # makes way for another.
      WORTH_A_START = 10

      # Orders units by their microseconds and then by position: as one number, as comparing pairs takes ten times
      # as long. Good for 16 million units.
      POSITIONS = 1 << 24

      # Tests in the queue.
      attr_reader :tests

      # `indexes` in ascending order, and so the urgent ones among them.
      def initialize(scheduler, indexes, workers, urgent: [])
        @scheduler = scheduler
        @workers = workers
        @indexes = indexes.dup
        @urgent = urgent.dup
        @retries = []
        @seconds = @cost = 0.0
        @tests = @unmeasured = 0
        @indexes.each { |index| count(index, 1) }
        @long = @cost / workers * LONG
        @setup = scheduler.setup
        @longest = longest_first
      end

      def empty? = size.zero?
      def size = @indexes.size + @retries.size

      # The next unit for a worker whose last one was `last`, -1 if it has run none. Nil if it has
      # come too far, for all there are or for one that cannot wait. The block tells whether there is
      # another worker for the units that this one would leave behind.
      def next_after(last, &)
        return @retries.first if last.negative? && @retries.any?
        return if @indexes.empty? || last > @indexes.last || in_the_way?(last)

        brought_forward(last, &) || first_after(last, @indexes)
      end

      # Whether a worker whose last unit was `last` can take everything there is.
      def open_to?(last) = last < (@indexes.first || 0)

      def take(index)
        count(index, -1)
        return if @retries.delete(index)

        remove(index, @indexes)
        remove(index, @urgent) if includes?(@urgent, index)
      end

      def put_back(indexes)
        return if indexes.empty?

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
        index = first_after(last, @urgent) || long(last)
        index if index && (index == @indexes.first || yield)
      end

      # Whether the longest unit would hold up the end, and this worker has come too far for it and for all others
      # that would. It could go on with short ones, but then nobody else starts in time.
      def in_the_way?(last)
        # Mostly true, and quicker than a look at what has been taken.
        return false unless holds_up?(@longest.first)

        @longest.shift until includes?(@indexes, @longest.first)
        longest = @longest.first
        longest < last && @scheduler.cost(longest) > WORTH_A_START * @setup && holds_up?(longest) && long(last).nil?
      end

      # One that takes as long as all workers together would need for what is left, or nearly. There cannot be
      # more of them than twice the workers; those that have been taken are dropped here.
      def long(last)
        found = []
        while (index = @longest.first) && holds_up?(index)
          @longest.shift
          found << index if includes?(@indexes, index)
        end
        @longest.unshift(*found)
        found.find { |index| index > last }
      end

      # What takes no time at all does not, though all that is left may be like that.
      def holds_up?(index)
        cost = @scheduler.cost(index)
        cost.positive? && cost + head_start(cost) >= @cost / @workers
      end

      def head_start(cost) = cost < @long ? 0 : [(cost / 2.0) - @setup, 0].max

      # These three are for lists in ascending order.
      def first_after(last, list) = list.bsearch { |index| index > last }

      def includes?(list, index) = list.bsearch { |other| other >= index } == index

      # Nearly always the first, and only `shift` leaves the others where they are.
      def remove(index, list)
        list.first == index ? list.shift : list.delete_at(list.bsearch_index { |other| other >= index })
      end

      def longest_first = @indexes.sort_by { |index| index - ((@scheduler.cost(index) * 1_000_000).round * POSITIONS) }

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
