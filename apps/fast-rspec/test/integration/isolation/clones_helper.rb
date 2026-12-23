# frozen_string_literal: true

require_relative 'helper'

# Scenarios of a test database, its clones and what else goes by their names.
module ClonesHelper
  include IsolationHelper

  SERVERS = %w[postgres mysql].freeze
  ENGINES = [*SERVERS, 'sqlite'].freeze

  # Leaves Active Record connected to a test database of that name, with the users and posts tables.
  def template(engine, name)
    if engine == 'sqlite'
      # The timeout is the one that Rails writes into database.yml. Without it a process that opens the file while
      # another closes it gets "database is locked".
      connect('adapter' => 'sqlite3', 'database' => "#{name}.sqlite3", 'timeout' => 5000)
    else
      create_database(public_send(engine, name))
    end
    define_users
  end

  def connect(config)
    load_active_record
    ActiveRecord::Base.configurations = { 'test' => config }
    ActiveRecord::Base.establish_connection(:test)
  end

  def current_database = File.basename(ActiveRecord::Base.connection_db_config.database)

  def clone_name(name, id, run: nil) = "#{name}#{"_run#{run}" if run}#{separator}#{id}"

  # A database with a row, as Rails, another project or a person may have left it. Yields connected to it.
  def with_other_database(config, name)
    connection = ActiveRecord::Base.connection
    unless config['adapter'] == 'sqlite3'
      connection.execute("DROP DATABASE IF EXISTS #{connection.quote_column_name(name)}")
      connection.execute("CREATE DATABASE #{connection.quote_column_name(name)}")
    end
    connect_other(config, name)
    yield Other.connection
    Other.remove_connection
  end

  def connect_other(config, name)
    Object.const_set(:Other, Class.new(ActiveRecord::Base)) unless defined?(Other)
    Other.establish_connection(config.merge('database' => name))
  end

  def rows_of(config, name)
    connect_other(config, name)
    Other.connection.select_values('SELECT name FROM orders')
  ensure
    Other.remove_connection
  end

  def create_orders(connection)
    connection.create_table(:orders) { |t| t.string :name }
    connection.execute("INSERT INTO orders (name) VALUES ('precious')")
  end

  def name_by_worker(config, name)
    FileUtils.mkdir_p('config')
    yaml = { 'test' => config.merge('database' => config['database'].sub(name, 'NAME')) }.to_yaml
    File.write('config/database.yml', yaml.sub('NAME', "#{name}<%= ENV['TEST_ENV_NUMBER'] %>"))
  end

  def copy_table(connection, table)
    return if connection.table_exists?(table)

    columns = ActiveRecord::Base.connection.columns(table).map(&:name)
    connection.create_table(table, id: false) { |t| columns.each { |column| t.string column } }
  end

  def refusal
    yield
    nil
  rescue StandardError => e
    e.message
  end

  # Ends as a whole while the clones are in use, as with a machine.
  def killed_run
    in_killed_group do
      work = lambda do |_|
        FileUtils.touch("begun#{FastRspec::Runner.worker_id}")
        sleep(0.01) until File.exist?('begun0') && File.exist?('begun1')
        Process.kill('KILL', -Process.getpgrp)
      end
      run_workers(workers: 2, units: 2, work: work)
    end
  end

  # For a run that kills all its processes. They end in any order, and the last one gives up the lock: all
  # have the pipe, which is closed then.
  def in_killed_group
    ActiveRecord::Base.connection_handler.clear_all_connections!(:all)
    reader, writer = IO.pipe
    pid = fork do
      Process.setpgrp
      yield
    end
    writer.close
    reader.read
    Process.wait(pid)
  end
end
