# frozen_string_literal: true

require_relative 'clones_helper'

# For tests of what one run leaves in its PostgreSQL clones and the next one finds there.
module RunsHelper
  include ClonesHelper

  # A clone that is made anew has another number.
  DATABASE = 'SELECT oid FROM pg_database WHERE datname = current_database()'

  def execute(*statements) = statements.each { |sql| ActiveRecord::Base.connection.execute(sql) }

  def value(sql) = User.connection.select_value(sql)

  # What the workers see, by run, and after that whatever they do.
  def runs(count, see)
    Array.new(count) do
      seen = run_workers(workers: 2) do
        found = see.call
        yield
        found
      end
      seen.sort.map(&:last)
    end
  end

  # Another database with a row in its table of orders, and a way there.
  def elsewhere(config)
    with_other_database(config, 'frs_elsewhere') { |connection| create_orders(connection) }
    execute('CREATE EXTENSION postgres_fdw',
            "CREATE SERVER elsewhere FOREIGN DATA WRAPPER postgres_fdw OPTIONS (dbname 'frs_elsewhere')",
            "CREATE USER MAPPING FOR CURRENT_USER SERVER elsewhere OPTIONS (user '#{config['username']}')")
  end

  # A role that is no administrator, and has made all that is in the database.
  def as_owner(root)
    unless value("SELECT 1 FROM pg_roles WHERE rolname = 'frs_owner'")
      execute("CREATE ROLE frs_owner LOGIN CREATEDB PASSWORD 'pw'")
    end
    execute("ALTER DATABASE #{root['database']} OWNER TO frs_owner", 'GRANT ALL ON SCHEMA public TO frs_owner',
            'GRANT ALL ON ALL TABLES IN SCHEMA public TO frs_owner')
    %w[users posts schema_migrations ar_internal_metadata].each do |name|
      execute("ALTER TABLE #{name} OWNER TO frs_owner")
    end
    connect(root.merge('username' => 'frs_owner', 'password' => 'pw'))
  end
end
