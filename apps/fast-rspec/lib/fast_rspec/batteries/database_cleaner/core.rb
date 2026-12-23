# frozen_string_literal: true

require 'fast_rspec/upstream'
require 'forwardable'
require 'fast_rspec/batteries/database_cleaner/version'
require 'fast_rspec/batteries/database_cleaner/cleaners'

module DatabaseCleaner
  class << self
    extend Forwardable

    attr_accessor :allow_remote_database_url, :allow_production, :url_allowlist
    attr_writer :cleaners

    alias url_whitelist url_allowlist
    alias url_whitelist= url_allowlist=

    def_delegators :cleaners, :[], :strategy, :strategy=, :start, :clean, :clean_with, :cleaning

    def cleaners
      (@worker_cleaners && @worker_cleaners[FastRspec::Runner.worker_id]) || (@cleaners ||= Cleaners.new)
    end

    # Under the thread pool a strategy is per-example state shared by every worker, so each
    # worker gets its own copy of what the suite configured while loading.
    def isolate_worker(id)
      own = Cleaners.new((@cleaners ||= Cleaners.new).transform_values(&:dup))
      @worker_cleaners = (@worker_cleaners || {}).merge(id => own).freeze
    end
  end
end
