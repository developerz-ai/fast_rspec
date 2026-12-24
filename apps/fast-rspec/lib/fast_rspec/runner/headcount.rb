# frozen_string_literal: true

module FastRspec
  module Runner
    # How many workers a run has, and why it has no more, for FAST_RSPEC_DEBUG=1.
    module Headcount
      class << self
        # Where the settings leave no room for a second one.
        def one(config)
          reason = if config.workers_forced? then 'as asked for'
                   elsif config.divided? then 'as TEST_ENV_NUMBER or PARALLEL_TEST_GROUPS numbers this process'
                   else 'as there is one CPU'
                   end
          "1 worker, #{reason}"
        end

        # `units` is the number of test classes and groups, or parts of them.
        def of(pool, units, config)
          if pool.kind == :serial
            return "1 worker, as #{units < 2 ? 'there is nothing to divide' : 'the suite was too short last time'}"
          end

          kind = pool.kind == :fork ? 'processes' : 'threads'
          "#{'up to ' unless config.workers_forced?}#{pool.size} workers (#{kind}), #{limit(pool.size, units, config)}"
        end

        private

        def limit(size, units, config)
          if config.every_worker then 'as each has something to set up'
          elsif size == units && size < config.workers then 'one for each part of the suite'
          elsif config.workers_forced? then 'as asked for'
          elsif size < config.workers then 'as there is memory for no more'
          elsif size == Machine.new.processors then 'one for each CPU'
          else 'as the project allows no more'
          end
        end
      end
    end
  end
end
