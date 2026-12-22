# frozen_string_literal: true

require_relative 'helper'

# Runs a scenario in a project with the users and posts tables and DatabaseCleaner loaded.
module CleanerHelper
  COMPAT = File.expand_path('../../../lib/compat', __dir__)

  def with_cleaner(server)
    config = public_send(server, "frs_cleaner_#{server}_test") unless server == :sqlite
    in_project do
      if config
        create_database(config)
      else
        load_active_record
        ActiveRecord::Base.establish_connection(adapter: 'sqlite3', database: 'app_test.sqlite3')
      end
      define_users
      ActiveRecord::Schema.define(version: 2) { create_table(:idle) }
      require_battery('active_record')
      yield User.connection
    end
  end

  def require_battery(name)
    $LOAD_PATH.unshift(COMPAT)
    require "database_cleaner/#{name}"
  end
end
