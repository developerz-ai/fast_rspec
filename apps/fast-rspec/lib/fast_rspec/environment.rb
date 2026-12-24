# frozen_string_literal: true

module FastRspec
  # What the FAST_RSPEC_ variables ask for, read and checked here.
  #
  # - An empty one is not set. CI systems make that of a setting that somebody has left out.
  # - What no run can go by, as `abc` for a number of workers, ends the run before its first test, with status 64.
  # - What has no effect, as a misspelt name, is mentioned and the run goes on: a suite may have been green with it for
  #   years.
  class Environment
    PREFIX = 'FAST_RSPEC_'

    # For wrong usage, as on the command line.
    USAGE = 64

    WORKERS = 'FAST_RSPEC_WORKERS'
    POOL = 'FAST_RSPEC_POOL'
    CONFIRM = 'FAST_RSPEC_CONFIRM'
    DEBUG = 'FAST_RSPEC_DEBUG'
    DISABLE = 'FAST_RSPEC_DISABLE'

    POOLS = %w[fork thread].freeze

    # Of a switch, what changes nothing and does not claim to.
    PLAIN = { CONFIRM => ['0', '1', 'true', nil], DEBUG => ['0', '1', 'false', nil] }.freeze

    # What DISABLE switches off: batteries, upstream gems that are set up, what each worker has of its own, or all of
    # that, and loading ahead of the workers.
    PARTS = %w[
      factory_bot faker vcr webmock database_cleaner simplecov
      capybara devise shoulda time_helpers
      isolation connections databases redis storage cache generators executors
      warm_up
    ].freeze

    SAID = [] # rubocop:disable Style/MutableConstant -- the variables that this process or its parent has spoken of
    private_constant :SAID

    # The run cannot go on, for a reason that has been given. Not `exit`, which leaves the end to others: RSpec
    # would sum up a run of no examples, and Minitest turn the status into 1.
    def self.stop
      [$stdout, $stderr].each(&:flush)
      exit!(USAGE)
    end

    def initialize
      ENV.delete_if { |name, value| name.start_with?(PREFIX) && value.empty? }
    end

    # Nil if nobody has asked for a number. 0 and less are a serial run.
    def workers
      value = ENV.fetch(WORKERS, nil)
      return unless value

      Integer(value, exception: false) || refuse("#{WORKERS}=#{value} is no number of workers, such as 4")
    end

    # Only a run that is divided needs one, so a wrong one is for Runner.pool_for to stop at.
    def pool = @pool ||= ENV.fetch(POOL, nil)&.to_sym

    def confirm? = ENV.fetch(CONFIRM, nil) != '0'

    def disabled = parts.map(&:to_sym)

    # When a run begins, and not in every process of the app that loads us.
    def review
      check
      mention
      nil # so nothing is wrong
    end

    private

    def check
      workers
      partition = ENV.fetch(Runner::Partition::VARIABLE, nil)
      return if partition.nil? || partition == Runner::Partition::FAILED

      Runner::Partition.resolve(partition) { |problem| refuse("#{Runner::Partition::VARIABLE}: #{problem}") }
    end

    # Says it once: not for each of two suites that `fast_rspec` starts, nor in a program that a test starts, which
    # does not find the variable any more. Whoever makes the configuration still has to see the one for the pool.
    def mention
      remarks.compact.each do |name, text|
        Runner.say(text) unless SAID.include?(name)
        SAID << name
        Runner.take_variable(name) unless name == POOL && @pool.nil?
      end
      known = parts & PARTS
      ENV[DISABLE] = known.join(',') if known.any?
    end

    def parts = @parts ||= ENV.fetch(DISABLE, '').split(',').map(&:strip).reject(&:empty?)

    def remarks
      [misnamed_pool, unknown_parts, ignored(CONFIRM, '0 has the first failure count'),
       ignored(DEBUG, '1 says what is found and set up')]
    end

    def misnamed_pool
      value = ENV.fetch(POOL, nil)
      [POOL, "#{POOL}=#{value} is neither #{POOLS.join(' nor ')}"] unless value.nil? || POOLS.include?(value)
    end

    def unknown_parts
      unknown = (parts - PARTS).join(' and no ')
      return if unknown.empty?

      [DISABLE, "#{DISABLE}: there is no #{unknown} to switch off, only #{PARTS.sort.join(', ')}"]
    end

    def ignored(name, meaning)
      value = ENV.fetch(name, nil)
      [name, "#{name}=#{value} is ignored: #{meaning}, nothing else does"] unless PLAIN.fetch(name).include?(value)
    end

    def refuse(problem)
      Runner.say(problem)
      Environment.stop
    end
  end
end
