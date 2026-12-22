# frozen_string_literal: true

module FactoryBot
  # An enumerator a sequence starts from. Its fiber answers only to the thread that started it,
  # and worker threads take turns with one sequence, so a thread that finds it started elsewhere
  # replays it in its own up to where it stands. That needs the position from the first value:
  # an enumerator advanced before the sequence got it keeps upstream's behavior instead.
  class EnumeratorCursor
    # Where JRuby and TruffleRuby keep a started enumerator's fiber.
    RUNNING = %i[@__generator__ @generator].freeze
    # Ruby's own, whatever a subclass made of `dup`. CRuby's refuses to copy a started one.
    COPY = Enumerator.instance_method(:initialize_copy)
    private_constant :RUNNING, :COPY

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

    def locate
      @position = 0 unless started?
      @located = true
    end

    # Asked without drawing a value, which would run the enumerator's own code once too often.
    def started?
      return true if RUNNING.any? { |name| @enumerator.instance_variable_get(name) }

      COPY.bind_call(@enumerator.class.allocate, @enumerator)
      false
    rescue TypeError
      true
    end
  end
end
