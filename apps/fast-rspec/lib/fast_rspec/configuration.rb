# frozen_string_literal: true

require 'etc'

module FastRspec
  # User-facing knobs. Defaults are the zero-config path; every field is optional.
  class Configuration
    attr_accessor :pool
    attr_reader :workers

    # The suite's seed, once a run knows it.
    attr_accessor :seed

    def initialize
      requested = ENV.fetch('FAST_RSPEC_WORKERS', nil)
      @workers = Integer(requested || Etc.nprocessors)
      @workers_forced = !requested.nil?
      @pool = (ENV['FAST_RSPEC_POOL'] || default_pool).to_sym
      # A CI matrix may set fork for every Ruby.
      @pool = :thread if @pool == :fork && !Process.respond_to?(:fork)
      @disabled = ENV.fetch('FAST_RSPEC_DISABLE', '').split(',').map { |name| name.strip.to_sym }
    end

    # Asking for a number of workers means wanting them even when the suite is tiny.
    def workers=(count)
      @workers = Integer(count)
      @workers_forced = true
    end

    def workers_forced? = @workers_forced

    def batteries = self

    def disable(*names) = @disabled.concat(names.map(&:to_sym))

    def disabled?(name) = @disabled.include?(name.to_sym)

    private

    # fork where it's cheap and real (CRuby); threads where there is no GVL.
    def default_pool
      RUBY_ENGINE == 'ruby' && Process.respond_to?(:fork) ? :fork : :thread
    end
  end
end
