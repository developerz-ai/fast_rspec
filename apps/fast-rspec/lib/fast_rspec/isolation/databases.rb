# frozen_string_literal: true

module FastRspec
  module Isolation
    # One SQL database per worker, cloned from the one the suite was prepared on.
    module Databases
      autoload :ActiveRecordStore, 'fast_rspec/isolation/databases/active_record_store'
      autoload :Clones,            'fast_rspec/isolation/databases/clones'
      autoload :Mysql,             'fast_rspec/isolation/databases/mysql'
      autoload :Postgresql,        'fast_rspec/isolation/databases/postgresql'
      autoload :SequelStore,       'fast_rspec/isolation/databases/sequel_store'
      autoload :SQLite,            'fast_rspec/isolation/databases/sqlite'
      autoload :UserNames,         'fast_rspec/isolation/databases/user_names'
      autoload :WorkerHandler,     'fast_rspec/isolation/databases/worker_handler'

      # Signs that a parallelize_setup block chooses the worker's database itself.
      USER_SETUP = /establish_connection|connects_to|create_and_load_schema|_database\s*=|CREATE DATABASE/i

      ENGINES = {
        'postgresql' => :Postgresql, 'postgis' => :Postgresql, 'postgres' => :Postgresql,
        'mysql2' => :Mysql, 'trilogy' => :Mysql, 'mysql' => :Mysql,
        'sqlite3' => :SQLite, 'sqlite' => :SQLite
      }.freeze

      class << self
        def applies? = stores.any?

        def configured_by_user? = ParallelizeSetup.mentions?(USER_SETUP) || rails_opt_out?

        def prepare
          @clones = Clones.new
          @active = Isolation.enabled?(:databases) && !configured_by_user?
          @stores = stores
          @stores.each { |store| store.prepare(@clones) } if @active
          # Before anything is cloned: a database with connections cannot be a template.
          disconnect
          @stores.each(&:create_user_named) if @active
        end

        # Also when nothing is isolated: a socket shared by two processes corrupts both. The
        # parent may have connected again since the last fork, reporting a result for example.
        def disconnect = stores.each(&:disconnect)

        def boot(id)
          @stores.each { |store| store.boot(id) } if @active
        end

        def release(id)
          return unless @active

          @stores.each { |store| store.release(id) }
          @clones.release(id)
        end

        # While true, Rails' own per-worker database setup must stay out of the way.
        def active? = @active ? true : false

        def engine_for(adapter)
          name = ENGINES[adapter.to_s]
          name && const_get(name)
        end

        # The names ActiveRecord::TestDatabases gives, so code written against them keeps working.
        def clone_name(template, id)
          rails_dash = defined?(::ActiveRecord) && ::ActiveRecord.gem_version < Gem::Version.new('8.1.0.a')
          "#{template}#{rails_dash ? '-' : '_'}#{id}"
        end

        private

        def stores
          found = []
          found << ActiveRecordStore.new if defined?(::ActiveRecord::Base)
          found << SequelStore.new if defined?(::Sequel::DATABASES)
          found
        end

        # Rails 8.1's documented switch for "do not give my workers databases".
        def rails_opt_out?
          defined?(::ActiveSupport) && ::ActiveSupport.respond_to?(:parallelize_test_databases) &&
            ::ActiveSupport.parallelize_test_databases == false
        end
      end
    end
  end
end
