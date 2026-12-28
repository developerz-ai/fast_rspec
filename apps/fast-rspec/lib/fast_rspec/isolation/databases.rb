# frozen_string_literal: true

module FastRspec
  module Isolation
    # One SQL database per worker, cloned from the one the suite was prepared on.
    module Databases
      autoload :ActiveRecordStore, 'fast_rspec/isolation/databases/active_record_store'
      autoload :Adapters,          'fast_rspec/isolation/databases/adapters'
      autoload :Clones,            'fast_rspec/isolation/databases/clones'
      autoload :KeptConnections,   'fast_rspec/isolation/databases/kept_connections'
      autoload :Mysql,             'fast_rspec/isolation/databases/mysql'
      autoload :Newcomers,         'fast_rspec/isolation/databases/newcomers'
      autoload :Postgresql,        'fast_rspec/isolation/databases/postgresql'
      autoload :Remade,            'fast_rspec/isolation/databases/remade'
      autoload :Runs,              'fast_rspec/isolation/databases/runs'
      autoload :SequelStore,       'fast_rspec/isolation/databases/sequel_store'
      autoload :SQLite,            'fast_rspec/isolation/databases/sqlite'
      autoload :Urls,              'fast_rspec/isolation/databases/urls'
      autoload :UserNames,         'fast_rspec/isolation/databases/user_names'
      autoload :WorkerHandler,     'fast_rspec/isolation/databases/worker_handler'

      # Signs that a parallelize_setup block chooses the worker's database itself: it assigns or
      # extends a name, or connects to something. To connect without saying to what is to reconnect.
      USER_SETUP = /establish_connection\b(?![ \t]*(?:\(\s*\)|[;}]|$))|connects_to|create_and_load_schema|
                    CREATE\ DATABASE|database\w*['"]?\]?\s*(?:(?:\+|\|\|)?=(?![=~])|<<)/ix

      ENGINES = {
        'postgresql' => :Postgresql, 'postgis' => :Postgresql, 'postgres' => :Postgresql,
        'mysql2' => :Mysql, 'trilogy' => :Mysql, 'mysql' => :Mysql,
        'sqlite3' => :SQLite, 'sqlite' => :SQLite
      }.freeze

      class << self
        # True in a run that Rails itself would divide: its workers load the schema into databases of
        # its own naming, and rows that somebody left in the test database never reach them. Any other
        # suite would run on that database, and may count on what it finds there.
        attr_accessor :schema_only

        # Whether a test database of Active Record holds any.
        def rows?
          Isolation.enabled?(:databases) && !configured_by_user? && defined?(::ActiveRecord::Base) &&
            ActiveRecordStore.new.rows?
        end

        def applies? = stores.any?

        def configured_by_user? = ParallelizeSetup.mentions?(USER_SETUP) || rails_opt_out?

        def prepare
          @clones = Clones.new
          @active = Isolation.enabled?(:databases) && !configured_by_user?
          @stores = stores
          @stores.each { |store| store.prepare(@clones) } if @active
          @clones.claim(FastRspec.configuration.workers)
          moves(0) if @active && FastRspec.configuration.pool == :fork # so that it is known which servers are the same
          # Before anything is cloned: a database with connections cannot be a template.
          disconnect
          @stores.grep(ActiveRecordStore).each(&:disconnect_loose) if @active
          @clones.create_user_named(FastRspec.configuration.workers)
          watch_exit unless @exit_watched
        ensure
          @clones.share
        end

        # Also when nothing is isolated: a socket shared by two processes corrupts both. The
        # parent may have connected again since the last fork, reporting a result for example.
        def disconnect = stores.each(&:disconnect)

        def boot(id)
          return unless @active

          # An exit handler of a test may still use the database, and SQLite would make it again. This is there
          # before the clones are, as the worker is told to leave if another cannot start. With deferred
          # shutdown the parent releases the slot instead, since several generations may still need it.
          unless Isolation.threads? || Runner::Hooks.deferred_shutdown?
            Isolation.after_exit_handlers { @clones.release(id) }
          end
          @clones.provision(id)
          @stores.each { |store| store.boot(id) }
          return if Isolation.threads?

          moves = moves(id)
          active_record = @stores.grep(ActiveRecordStore).first
          lead_variables(active_record ? active_record.agree(moves, id) : moves)
        end

        # What a variable said before it was made to lead to this worker's copy. Nil if it says something else by now,
        # or was left as it was.
        def original(variable)
          before, copy = @led&.fetch(variable, nil)
          before if copy && ENV[variable] == copy
        end

        def release(id)
          return unless @active

          @stores.each { |store| store.release(id) }
          @clones.release(id) if Isolation.threads?
        end

        # Close the managed pools without changing their database configuration. When a parked
        # worker eventually runs its hooks, these pools can reopen on the same named clone.
        def park(id)
          @stores.each { |store| store.release(id) } if @active
        end

        # In the parent, for a worker that has died without the above.
        def lost(id) = @clones.release(id)

        # A suite may well pass without its server. Tests that need it fail with the same error.
        def report_unreachable(database, error)
          warn("fast_rspec: workers share #{database}, which cannot be reached: #{error.message.lines.first&.chomp}")
        end

        # While true, Rails' own per-worker database setup must stay out of the way.
        def active? = @active ? true : false

        def engine_for(adapter)
          name = ENGINES[adapter.to_s]
          name && const_get(name)
        end

        # The names ActiveRecord::TestDatabases gives, so code written against them keeps working.
        # `run` is what Runs numbers it.
        def clone_name(template, id, run = 1)
          "#{template}#{"_run#{run}" if run > 1}#{rails_dash? ? '-' : '_'}#{id}"
        end

        private

        # Up to 8.0 Rails puts a dash there. Not for specs, which Rails has never made databases for: with a dash, SQL
        # that has the name without quotes is wrong.
        def rails_dash?
          return false if defined?(::RSpec::Core::Runner) || !defined?(::ActiveRecord)

          ::ActiveRecord.gem_version < Gem::Version.new('8.1.0.a')
        end

        # Variables of the environment that have to change for a worker.
        def moves(id) = Urls.moves(@clones.names(id)) { |*address| @clones.same_server?(*address) }

        def lead_variables(moves)
          @led = moves.to_h { |variable, copy| [variable, [ENV.fetch(variable, nil), copy]] }
          ENV.update(moves)
        end

        # Last of all, as exit handlers of tests may use their database.
        def watch_exit
          @exit_watched = true
          Isolation.after_exit_handlers do
            mention_strangers
            @clones.discard
          rescue StandardError => e
            Isolation.debug("cannot tell whose the databases are now: #{e.message}")
          end
        end

        def mention_strangers
          names = @clones.strangers
          return if names.empty?

          Runner.say("#{names.join(', ')} had been a worker's copy, and something that is not known here " \
                     'has made it again while the tests ran. It is left as it is, so the next run takes ' \
                     'other names. Drop it if nobody needs it.')
        end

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
