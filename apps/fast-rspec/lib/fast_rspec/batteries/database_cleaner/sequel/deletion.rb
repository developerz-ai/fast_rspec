# frozen_string_literal: true

require 'fast_rspec/batteries/database_cleaner/sequel/truncation'

module DatabaseCleaner
  module Sequel
    class Deletion < Truncation
      private

      def empty_tables(tables)
        tables = tables_with_rows(tables) unless delete_triggers?
        return if tables.empty?

        db.transaction do
          without_foreign_keys(tables) { tables.each { |table| db[table.to_sym].delete } }
        end
      end

      def without_foreign_keys(tables, &)
        case db.database_type
        when :postgres then without_triggers(tables, &)
        when :mysql then without_foreign_key_checks(&)
        else yield
        end
      end

      # A failure rolls the ALTERs back along with everything else.
      def without_triggers(tables)
        db.run('SET CONSTRAINTS ALL DEFERRED')
        toggle_triggers(tables, 'DISABLE')
        yield
        toggle_triggers(tables, 'ENABLE')
      end

      def toggle_triggers(tables, action)
        tables.each { |table| db.run(%(ALTER TABLE "#{table}" #{action} TRIGGER ALL)) }
      end

      # A session setting, so no rollback restores it.
      def without_foreign_key_checks
        previous = db.fetch('SELECT @@FOREIGN_KEY_CHECKS AS enabled').get(:enabled)
        db.run('SET FOREIGN_KEY_CHECKS = 0')
        yield
      ensure
        db.run("SET FOREIGN_KEY_CHECKS = #{previous}") if previous
      end
    end
  end
end
