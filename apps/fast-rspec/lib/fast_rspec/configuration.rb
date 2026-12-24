# frozen_string_literal: true

require_relative 'environment'

module FastRspec
  # User-facing knobs. Defaults are the zero-config path; every field is optional.
  class Configuration
    attr_accessor :pool
    attr_reader :workers

    # What the project itself says in TEST_ENV_NUMBER, such as `_sys`, to keep two runs at the same
    # time apart. Known from the start, as each worker replaces the variable. Empty if it is a number.
    attr_reader :env_suffix

    # Whether each of the workers starts, even if there is less to run than that: the project sets
    # something up in each of them, and may count them afterwards.
    attr_accessor :every_worker

    # Whether what fails in a parallel run runs again, alone, before it counts as a failure.
    attr_accessor :confirm_failures

    # The suite's seed, once a run knows it.
    attr_accessor :seed

    def initialize
      @environment = Environment.new
      requested = @environment.workers
      read_env_number
      @workers = requested || (divided? ? 1 : Runner::Machine.new.processors)
      @workers_forced = !requested.nil?
      @pool = requested_pool
      @confirm_failures = @environment.confirm?
      @disabled = @environment.disabled
    end

    # Whether the environment asks for a kind of workers that there is not. Runs in one process go on all the same.
    def misnamed_pool? = pool == @environment.pool && !Environment::POOLS.include?(pool.to_s)

    # When a run begins.
    def review_environment = @environment.review

    # Asking for a number of workers means wanting them even when the suite is tiny.
    def workers=(count)
      @workers = Integer(count)
      @workers_forced = true
    end

    def workers_forced? = @workers_forced

    # Rails' `parallelize(workers: 4)`, which it calls with the number of cores by default, says how
    # many there may be; not that a short run needs them all.
    def limit_workers(count)
      @workers = Integer(count) unless workers_forced?
    end

    # parallel_tests, turbo_tests and the like have started a process per core, this one among them,
    # and numbered them. Workers of ours would take the numbers, and so the databases, of the others.
    def divided? = @divided

    def batteries = self

    def disable(*names) = @disabled.concat(names.map(&:to_sym))

    def disabled?(name) = @disabled.include?(name.to_sym)

    private

    def requested_pool
      pool = @environment.pool || default_pool
      # A CI matrix may set fork for every Ruby.
      pool == :fork && !Process.respond_to?(:fork) ? :thread : pool
    end

    # Tools only count, and leave the first of their processes without a number.
    def read_env_number
      value = ENV.fetch('TEST_ENV_NUMBER', nil)
      number = value.to_s.match?(/\A\d*\z/)
      @env_suffix = number ? '' : value
      @divided = ENV.key?('PARALLEL_TEST_GROUPS') || (number && !value.nil?)
    end

    # fork where it's cheap and real (CRuby); threads where there is no GVL.
    def default_pool
      RUBY_ENGINE == 'ruby' && Process.respond_to?(:fork) ? :fork : :thread
    end
  end
end
