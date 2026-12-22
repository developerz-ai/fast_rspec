# frozen_string_literal: true

module RSpec
  module Core
    module Parallel
      # Feeds recorded events to the real reporter, in the order of the plan however the units
      # were spread. Once stopped, by `--fail-fast` or an interrupt, it reports what a serial
      # run still would have: hooks that clean up, and the ends of the groups under way.
      class Replay
        def initialize(plan, configuration, reporter)
          @configuration = configuration
          @reporter = reporter
          @steps = plan.steps.dup
          @arrived = {}.compare_by_identity
          @histories = {}.compare_by_identity
          @seconds = Hash.new(0.0).compare_by_identity
          @after_suite = []
          @before_suite_errors = []
          @open_groups = []
          @passed = true
          @stopped = @before_suite_reported = @in_example = false
          @skipped_groups = 0
        end

        def passed? = @passed && !@stopped && @steps.empty? && !RSpec.world.wants_to_quit

        def stopped? = @stopped

        def stop!
          @stopped = true
        end

        def add(unit, events, seconds, history)
          @arrived[unit] = [events, seconds]
          @histories[unit] = history
          advance
        end

        def add_crash(unit, reason, history)
          @passed = false
          add(unit, [Recorder.error_event("running #{unit.group.id}\n#{reason}")], 0.0, history)
        end

        # Every worker process runs the suite hooks, but they are reported once. An error in
        # any of them is reported, as that worker has run none of its examples.
        def before_suite(events)
          errors = events.select { |event| error?(event) }
          fresh = @before_suite_reported ? errors - @before_suite_errors : events
          @before_suite_reported = true
          @before_suite_errors |= errors
          fresh.each { |event| play(event, nil) }
          stop! if errors.any?
        end

        def after_suite(events) = @after_suite << events

        def finish
          advance
          finish_group(@open_groups.last) while @open_groups.any?
          @skipped_groups = 0
          @in_example = false
          # One process stands for all, preferably one that got through its hooks.
          reported = @after_suite.max_by(&:size) || []
          errors = @after_suite.flatten(1).select { |event| error?(event) }
          (reported + (errors.uniq - reported)).each { |event| play(event, nil) }
        end

        # Repeats, in one process, what the worker with the first failure had run until then.
        def reproduction_command
          return unless @first_failure

          history = @histories[@first_failure]
          units = history.take(history.index { |unit| unit.equal?(@first_failure) } + 1)
          seed = @configuration.seed
          # `defined:SEED` keeps the order and still seeds the random numbers of each unit.
          order = @configuration.seed_used? ? "--seed #{seed}" : "--order defined:#{seed}"
          settings = FastRspec.configuration
          "FAST_RSPEC_WORKERS=#{settings.workers} FAST_RSPEC_POOL=#{settings.pool} " \
            "#{Parallel.sequence_variable(units)} rspec #{order} #{selection(units).join(' ')}"
        end

        private

        # Exactly the examples the units ran, so that filters such as `-e` need not be repeated:
        # a unit's group where none of its examples was filtered out, otherwise each example.
        def selection(units)
          ids = units.flat_map do |unit|
            whole = unit.examples.size == unit.groups.sum { |group| group.examples.size }
            whole ? [unit.group.id] : unit.examples.map(&:id)
          end
          ids.uniq.group_by { |id| Example.parse_id(id).first }.map do |file, of_file|
            Shellwords.escape("#{file}[#{of_file.map { |id| Example.parse_id(id).last }.join(',')}]")
          end
        end

        def error?(event) = event.first == :non_example_error

        def advance
          until @steps.empty? || @stopped
            kind, item = @steps.first
            return if kind == :unit && !@arrived.key?(item)

            @steps.shift
            case kind
            when :open then start_group(item)
            when :close then finish_group(item)
            when :unit then play_unit(item)
            end
          end
        end

        def play_unit(unit)
          events, seconds = @arrived.delete(unit)
          @seconds[unit.group.parent_groups.last] += seconds
          depth = @open_groups.size
          events.each { |event| play(event, unit) }
          finish_group(@open_groups.last) while @open_groups.size > depth # cut short by `exit`
        end

        def start_group(group)
          @open_groups.push(group)
          @reporter.example_group_started(group)
        end

        def finish_group(group)
          @open_groups.pop
          @reporter.example_group_finished(group)
          @reporter.example_group_ran(group, @seconds[group]) if group.top_level?
        end

        def play(event, unit)
          return if @stopped && skip?(event.first)

          kind, *details = event
          case kind
          when :output then write(*details)
          when :group_started then start_group(unit.groups[*details])
          when :group_finished then finish_group(unit.groups[*details])
          when :example_started then @reporter.example_started(unit.examples[*details])
          when :example_finished then example_finished(unit, *details)
          when :uneventful_pass then uneventful_pass(unit, *details)
          when :deprecation then deprecation(*details)
          else @reporter.public_send(kind, *details)
          end
        end

        # Groups and examples that would not have been started any more, and all in them.
        def skip?(kind)
          case kind
          when :group_started then @skipped_groups += 1
          when :example_started then @in_example = true
          when :example_finished
            @in_example = false
            return true
          when :uneventful_pass then return true
          when :group_finished
            return false if @skipped_groups.zero?

            @skipped_groups -= 1
            return true
          end
          @in_example || @skipped_groups.positive?
        end

        def uneventful_pass(unit, index, started_at, finished_at)
          example = unit.examples[index]
          @reporter.example_started(example)
          example.restore_result(Result.passed(started_at, finished_at))
          @reporter.example_finished(example)
          @reporter.example_passed(example)
        end

        def example_finished(unit, index, result)
          example = unit.examples[index]
          result = Result.load(result) if result.is_a?(Array)
          result.give_to(example)
          @reporter.example_finished(example)
          @reporter.public_send(:"example_#{example.execution_result.status}", example)
          return unless example.execution_result.status == :failed

          @passed = false
          @first_failure ||= unit
          stop! if @reporter.fail_fast_limit_met?
        end

        def deprecation(hash)
          @reporter.deprecation(hash)
        rescue DeprecationError
          nil # the example has seen it already
        end

        def write(stream, text)
          (stream == :out ? $stdout : $stderr).write(text)
        end
      end
    end
  end
end
