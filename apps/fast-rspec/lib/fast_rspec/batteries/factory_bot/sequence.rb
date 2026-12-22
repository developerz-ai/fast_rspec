# frozen_string_literal: true

require_relative 'counter'
require_relative 'enumerator_cursor'

module FactoryBot
  # A generator of unique values. Taking a value is atomic, so workers sharing the process
  # never see the same one; the block runs outside the lock.
  class Sequence
    attr_reader :name, :aliases, :uri_manager

    class << self
      def find(*uri_parts)
        raise ArgumentError, 'wrong number of arguments, expected 1+' if uri_parts.empty?

        request(UriManager.build_uri(*uri_parts))
      end

      # A lookup by a test, not by a definition: reason enough to load the definitions.
      def request(uri) = find_by_uri(uri) || Internal.load_definitions_on_demand || find_by_uri(uri)

      def find_by_uri(uri)
        uri = uri.to_sym
        globals = Internal.sequences
        return globals.find(uri) if globals.registered?(uri)

        # A global name with spaces or slashes differs from its URI.
        Internal.inline_sequences.at(uri) || globals.detect { |sequence| sequence.has_uri?(uri) }
      end
    end

    def initialize(name, *args, &block)
      options = Arguments.extract_options!(args)
      start = args.first || 1
      @name = name
      @aliases = options.fetch(:aliases, []).map(&:to_sym)
      @uri_manager = UriManager.new(names, paths: options[:uri_paths])
      @value = if start.is_a?(Enumerator) then EnumeratorCursor.new(start)
               elsif start.respond_to?(:peek) then start
               else Counter.new(start)
               end
      @block = block
      @lock = Mutex.new
    end

    def names = [@name, *@aliases]
    def has_name?(name) = names.include?(name.to_sym)
    def has_uri?(uri) = @uri_manager.include?(uri)

    def next(scope = nil)
      value = @lock.synchronize { take }
      return value unless @block

      scope ? scope.instance_exec(value, &@block) : @block.call(value)
    end

    # `next` for the DSL: a block that failed, or that only touched the definition it was
    # written in, was called without the scope it needs.
    def draw(scope)
      value = self.next(scope)
      raise SequenceAbuseError if value.is_a?(String) && value.start_with?('#<FactoryBot::Declaration')

      value
    rescue StandardError
      raise ArgumentError, "Sequence '#{@uri_manager.first}' failed to return a value. " \
                           'Perhaps it needs a scope to operate? (scope: <object>)'
    end

    def rewind = @lock.synchronize { @value.rewind }

    def set_value(new_value) # rubocop:disable Naming/AccessorMethodName -- upstream name
      @lock.synchronize do
        if can_set_value_directly?(new_value) then @value.set_value(new_value)
        elsif can_set_value_by_index? then move_to_index(new_value)
        else seek(new_value)
        end
      end
    end

    private

    def take
      value = @value.peek
      @value.next
      value
    end

    def can_set_value_directly?(value)
      value.is_a?(Integer) && @value.is_a?(Counter) && @value.integer?
    end

    def can_set_value_by_index? = @value.respond_to?(:find_index)

    def move_to_index(target)
      index = @value.find_index(target) || not_found(target)
      @value.rewind
      index.times { @value.next }
    end

    # Values like "a".."zz" can only be reached by stepping there from the start.
    def seek(target)
      original = @value.peek
      @value.rewind
      not_found(target) unless step_to(target, FactoryBot.sequence_setting_timeout)
    rescue ArgumentError
      @value.rewind
      step_to(original)
      raise
    end

    def step_to(target, timeout = nil)
      deadline = now + timeout if timeout
      until @value.peek == target
        return false if deadline && now > deadline

        @value.next
      end
      true
    rescue StopIteration
      false
    end

    def now = Process.clock_gettime(Process::CLOCK_MONOTONIC)

    def not_found(value) = raise(ArgumentError, "Unable to find '#{value}' in the sequence.")
  end
end
