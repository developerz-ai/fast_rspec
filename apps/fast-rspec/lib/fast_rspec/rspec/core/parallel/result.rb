# frozen_string_literal: true

module RSpec
  module Core
    module Parallel
      # The outcome of an example, taken from it where it ran and given back to the same
      # example when the parent reports it.
      class Result
        FIELDS = %i[status started_at finished_at run_time pending_message pending_fixed].freeze
        # Rebuilt from the example itself, or the same in every process.
        COMPUTED_KEYS = %i[execution_result example_group block last_run_status].freeze

        def self.take(example, metadata_before)
          result = example.execution_result
          new(FIELDS.map { |name| result.public_send(name) }, result.exception, result.pending_exception,
              *changes_in(example, metadata_before))
        end

        # Hooks and matchers add metadata, for instance the generated description, and may
        # delete keys. Returns the changed values and the deleted keys.
        def self.changes_in(example, before)
          return [{}, []] unless example.metadata_touched?

          before ||= example.rebuilt_metadata
          metadata = example.metadata
          changed = metadata.reject do |key, value|
            COMPUTED_KEYS.include?(key) || (before.key?(key) && (before[key].equal?(value) || before[key] == value))
          end
          [changed, before.keys.reject { |key| metadata.key?(key) || COMPUTED_KEYS.include?(key) }]
        end

        # Of an example that had nothing else to tell; the times are in nanoseconds.
        def self.passed(started_at, finished_at)
          Example::ExecutionResult.new.tap do |result|
            result.started_at = ::Time.at(0, started_at, :nanosecond)
            result.record_finished(:passed, ::Time.at(0, finished_at, :nanosecond))
          end
        end

        # The same as a Result.
        def self.uneventful(...)
          result = passed(...)
          new(FIELDS.map { |name| result.public_send(name) }, nil, nil, {}, [])
        end

        # What a worker sends, as a thread or as a process.
        def self.wrap(result) = result.is_a?(Array) ? load(result) : result

        def initialize(fields, exception, pending_exception, metadata, deleted_keys)
          @fields = fields
          @exception = exception
          @pending_exception = pending_exception
          @metadata = metadata
          @deleted_keys = deleted_keys
        end

        def dump
          [@fields, Transfer.dump_exception(@exception), Transfer.dump_exception(@pending_exception),
           @metadata.transform_values { |value| Transfer.value(value) }, @deleted_keys]
        end

        def self.load(dumped)
          fields, exception, pending_exception, metadata, deleted_keys = dumped
          new(fields, Transfer.load_exception(exception), Transfer.load_exception(pending_exception), metadata,
              deleted_keys)
        end

        # Why the example failed, or nil if it did not.
        def failure = (@exception if @fields.first == :failed)

        def pending? = @fields.first == :pending

        def give_to(example)
          result = Example::ExecutionResult.new
          FIELDS.zip(@fields) { |name, value| result.public_send(:"#{name}=", value) }
          result.exception = @exception
          result.pending_exception = @pending_exception
          metadata = example.metadata unless @deleted_keys.empty?
          @deleted_keys.each { |key| metadata.delete(key) }
          example.restore_result(result, @metadata)
        end
      end
    end
  end
end
