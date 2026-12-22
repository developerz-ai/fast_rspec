# frozen_string_literal: true

module FactoryBot
  # An enumerator a sequence starts from. Its fiber answers only to the thread that started it,
  # and worker threads take turns with one sequence, so a thread that finds it started elsewhere
  # replays it in its own up to where it stands. That needs the position from the first value:
  # an enumerator advanced before the sequence got it keeps upstream's behavior instead.
  class EnumeratorCursor
    def initialize(enumerator)
      @enumerator = enumerator
      @position = nil
      @located = false
    end

    def peek = here { @enumerator.peek }

    def next
      value = here { @enumerator.next }
      @position += 1 if @position
      value
    end

    def rewind
      @enumerator.rewind
      @position = 0
      @located = true
    end

    def find_index(value) = @enumerator.find_index(value)

    private

    def here
      locate unless @located
      yield
    rescue FiberError
      raise unless @position

      @enumerator.rewind
      @position.times { @enumerator.next }
      yield
    end

    # Only a thread of its own can start the enumerator without taking it from another; if one
    # does, the first value is still ahead.
    def locate
      @position = Thread.new do
        @enumerator.peek
        0
      rescue StopIteration
        0
      rescue FiberError
        nil
      end.value
      @located = true
    end
  end
end
