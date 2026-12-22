# frozen_string_literal: true

module WebMock
  # Responses in order, the whole run repeated `times_to_repeat` times, then the last one forever.
  class ResponsesSequence
    attr_accessor :times_to_repeat

    def initialize(responses)
      @responses = responses
      @times_to_repeat = 1
      @position = 0
    end

    def end? = @times_to_repeat.zero?

    def next_response
      return @responses.last if end?

      response = @responses[@position]
      @position += 1
      if @position >= @responses.size
        @position = 0
        @times_to_repeat -= 1
      end
      response
    end
  end
end
