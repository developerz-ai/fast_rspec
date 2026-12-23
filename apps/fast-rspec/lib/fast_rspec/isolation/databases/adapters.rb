# frozen_string_literal: true

module FastRspec
  module Isolation
    module Databases
      # The classes of Active Record that talk to databases we know, those loaded already and those that a
      # test loads. Adapters made from them (PostGIS) inherit what is done to them.
      module Adapters
        HOOKS = {
          active_record_postgresqladapter: :Postgresql, active_record_trilogyadapter: :Mysql,
          active_record_mysql2adapter: :Mysql, active_record_sqlite3adapter: :SQLite
        }.freeze

        # activerecord-jdbc-adapter puts classes of its own in the place of these, and runs no hook for them.
        JDBC = { SQLite3Adapter: :SQLite, PostgreSQLAdapter: :Postgresql, Mysql2Adapter: :Mysql }.freeze

        # Yields the class and our engine for it.
        def self.each
          HOOKS.each do |hook, engine|
            ::ActiveSupport.on_load(hook, yield: true) { |adapter| yield adapter, Databases.const_get(engine) }
          end
          return unless defined?(::ArJdbc)

          loaded = JDBC.select { |name, _engine| ::ActiveRecord::ConnectionAdapters.const_defined?(name) }
          loaded.each { |name, engine| yield ::ActiveRecord::ConnectionAdapters.const_get(name), Databases.const_get(engine) }
        end
      end
    end
  end
end
