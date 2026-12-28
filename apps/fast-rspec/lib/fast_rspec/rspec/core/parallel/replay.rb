# frozen_string_literal: true

module RSpec
  module Core
    module Parallel
      # Feeds recorded events to the real reporter, in the order of the plan however the units
      # were spread. Once stopped, by `--fail-fast` or an interrupt, it reports what a serial
      # run still would have: hooks that clean up, and the ends of the groups under way.
      class Replay
        # Seconds that the report waits, in all, for units that failed and run again when the others
        # are done. After that it goes on without them, and reports them last.
        PATIENCE = 10

        def initialize(plan, configuration, reporter)
          @configuration = configuration
          @reporter = reporter
          @steps = plan.steps.dup
          @units = plan.units
          @arrived = {}.compare_by_identity
          @postponed = {}.compare_by_identity
          @last = {}.compare_by_identity
          @histories = {}.compare_by_identity
          @random = {}.compare_by_identity
          @seconds = Hash.new(0.0).compare_by_identity
          @after_suite = []
          @open_groups = []
          @passed = true
          @stopped = @before_suite_reported = @in_example = @impatient = false
          @skipped_groups = 0
        end

        # The unit's result will take a while.
        def postpone(unit)
          @postponed[unit] = true
          advance
        end

        def passed? = @passed && !@stopped && @steps.empty? && !RSpec.world.wants_to_quit

        def stopped? = @stopped

        def stop!
          @stopped = true
        end

        # Everything that has run is to be reported, though units before it have not.
        def interrupt!
          @steps = @steps.each_with_object([]) do |(kind, item), kept|
            next if kind == :unit && !@arrived.key?(item)

            kind == :close && kept.last == [:open, item] ? kept.pop : kept << [kind, item]
          end
          advance
          stop!
        end

        def add(unit, events, seconds, history)
          @arrived[unit] = [events, seconds]
          @histories[unit] = history
          advance
        end

        def add_crash(unit, reason, history)
          @passed = false
          # The worker cannot say any more which it was.
          only = " (#{Parallel.label(unit.examples.first)})" if unit.examples.one?
          add(unit, [Recorder.error_event("running #{unit.group.id}#{only}\n#{reason}")], 0.0, history)
        end

        # Every worker process runs the suite hooks, but they are reported once.
        def before_suite(events)
          return if @before_suite_reported

          @before_suite_reported = true
          events.each { |event| play(event, nil) }
          stop! if events.any? { |event| Recorder.error?(event) }
        end

        def after_suite(events) = @after_suite << events

        def finish
          advance
          finish_group(@open_groups.last) while @open_groups.any?
          @reporter.sort_examples(serial_positions) if @last.any?
          @skipped_groups = 0
          @in_example = false
          # One process stands for all, preferably one that got through its hooks.
          reported = @after_suite.max_by(&:size) || []
          errors = @after_suite.flatten(1).select { |event| Recorder.error?(event) }
          (reported + (errors.uniq - reported)).each { |event| play(event, nil) }
        end

        # The unit has failed and drawn random numbers.
        def random(unit) = @random[unit] = true
        def random?(unit) = @random.key?(unit)

        # What the worker of the first failure, if there is any, had run by then: the unit that failed is the last.
        def before_first_failure
          return unless @first_failure

          history = @histories[@first_failure]
          history.take(history.index { |unit| unit.equal?(@first_failure) } + 1)
        end

        # Runs these units, one after another, in one process.
        def reproduction_command(units)
          seed = @configuration.seed
          # `defined:SEED` keeps the order and still seeds the random numbers of each unit.
          order = @configuration.seed_used? ? "--seed #{seed}" : "--order defined:#{seed}"
          settings = FastRspec.configuration
          "FAST_RSPEC_WORKERS=#{settings.workers} FAST_RSPEC_POOL=#{settings.pool} " \
            "#{Parallel.sequence_variable(units)} rspec #{order} #{selection(units).join(' ')}"
        end

        private

        # Exactly the examples the units ran, so that filters such as `-e` need not be repeated.
        def selection(units)
          units.flat_map { |unit| ids(unit) }.uniq.group_by { |id| Example.parse_id(id).first }.map do |file, of_file|
            Shellwords.escape("#{file}[#{of_file.map { |id| Example.parse_id(id).last }.join(',')}]")
          end
        end

        # The unit's group if it has all of its examples, those of its children included, otherwise each
        # example. A unit that has some positions among a group's examples needs all of these: positions
        # count from the first.
        def ids(unit)
          examples = unit.groups.flat_map(&:filtered_examples)
          whole = examples.size == unit.group.descendants.sum { |group| group.examples.size }
          whole ? [unit.group.id] : examples.map(&:id)
        end

        def advance
          until @steps.empty? || @stopped
            kind, item = @steps.first
            late = kind == :unit && late?(item)
            return if kind == :unit && !late && !@arrived.key?(item)

            @steps.shift
            late ? put_last(item) : take_step(kind, item)
          end
        end

        def take_step(kind, item)
          case kind
          when :open then start_group(item)
          when :close then finish_group(item)
          when :unit then play_unit(item)
          end
        end

        # Whether the report has waited long enough. From then on every failure is reported last, and
        # so they keep the order, and the numbers, of a serial run.
        def late?(unit)
          return false if @last.key?(unit)
          return impatient? if @postponed.key?(unit) && !@arrived.key?(unit)

          @impatient && @arrived.key?(unit) && Comparison.failures(@arrived[unit].first).any?
        end

        def impatient?
          now = FastRspec::Clock.now
          @waiting_since ||= now
          @impatient ||= now - @waiting_since > PATIENCE
        end

        # The groups around it start once more, unless they are the last already.
        def put_last(unit)
          @last[unit] = true
          groups = unit.enclosing_groups
          open = groups.drop_while { |group| @steps.last == [:close, group] && @steps.pop }
          @steps.concat(open.map { |group| [:open, group] }, [[:unit, unit]],
                        groups.reverse.map { |group| [:close, group] })
        end

        def play_unit(unit)
          events, seconds = @arrived.delete(unit)
          @seconds[unit.group.parent_groups.last] += seconds
          depth = @open_groups.size
          events.each { |event| play(event, unit) }
          finish_group(@open_groups.last) while @open_groups.size > depth # cut short by `exit`
        end

        def serial_positions
          @units.each_with_index.with_object({}.compare_by_identity) do |(unit, index), positions|
            unit.examples.each { |example| positions[example] = index }
          end
        end

        def enter_or_leave(group, kind) = kind == :group_started ? start_group(group) : finish_group(group)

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
          when :group_started, :group_finished then enter_or_leave(unit.groups[*details], kind)
          when :example_started then @reporter.example_started(unit.examples[*details])
          when :example_finished, :uneventful_passes, :non_example_error then __send__(kind, unit, *details)
          when :deprecation then deprecation(*details)
          when :quit then stop!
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
          when :uneventful_passes then return true
          when :group_finished
            return false if @skipped_groups.zero?

            @skipped_groups -= 1
            return true
          end
          @in_example || @skipped_groups.positive?
        end

        def uneventful_passes(unit, numbers)
          numbers.unpack('q*').each_slice(3) do |index, started_at, finished_at|
            example = unit.examples[index]
            @reporter.example_started(example)
            example.restore_result(Result.passed(started_at, finished_at))
            @reporter.example_finished(example)
            @reporter.example_passed(example)
          end
        end

        def example_finished(unit, index, result)
          example = unit.examples[index]
          Result.wrap(result).give_to(example)
          @reporter.example_finished(example)
          @reporter.public_send(:"example_#{example.execution_result.status}", example)
          return unless example.execution_result.status == :failed

          @passed = false
          @first_failure ||= unit
          stop! if @reporter.fail_fast_limit_met?
        end

        # In a hook of the suite if there is no unit.
        def non_example_error(unit, description)
          @first_failure ||= unit
          @reporter.non_example_error(description)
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
