# frozen_string_literal: true

module FactoryBot
  # An enumerator a sequence starts from. Its fiber answers only to the thread that started it,
  # and worker threads take turns with one sequence, so a thread that finds it started elsewhere
  # replays it in its own up to where it stands.
  class EnumeratorCursor
    def initialize(enumerator)
      @enumerator = enumerator
      @position = 0
    end

    def peek = here { @enumerator.peek }

    def next
      value = here { @enumerator.next }
      @position += 1
      value
    end

    def rewind
      @enumerator.rewind
      @position = 0
    end

    def find_index(value) = @enumerator.find_index(value)

    private

    def here
      yield
    rescue FiberError
      @enumerator.rewind
      @position.times { @enumerator.next }
      yield
    end
  end
end
