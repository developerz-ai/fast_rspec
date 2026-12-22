# frozen_string_literal: true

module FactoryBot
  # Enumerator-like cursor over `start.next.next…`. A callable start is resolved on first use.
  class Counter
    def initialize(start)
      @start = start
      @started = false
    end

    def peek
      rewind unless @started
      @value
    end

    def next = @value = peek.next

    def rewind
      @value = first
      @started = true
    end

    def set_value(value) # rubocop:disable Naming/AccessorMethodName -- mirrors Sequence#set_value
      raise ArgumentError, "Value cannot be less than: #{first}" if value < first

      @started = true
      @value = value
    end

    def integer? = first.is_a?(Integer)

    private

    def first
      @first ||= @start.respond_to?(:call) ? @start.call : @start
    end
  end
end
