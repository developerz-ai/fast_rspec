# frozen_string_literal: true

require 'fileutils'
require 'fast_rspec/isolation/databases/engine'

module FastRspec
  module Isolation
    module Databases
      # A database is a file, so a clone is a copy of it: cheap enough to make afresh for every
      # run and to delete afterwards.
      class SQLite < Engine
        SIDE_FILES = ['', '-wal', '-shm', '-journal'].freeze
        # The mark of a copy is the id that an application may give the files it makes, in the file's
        # header. Hardly any does; the copy of a file that has one keeps it, and passes for foreign.
        MARK = 'fRsp'
        MARK_AT = 68

        def self.memory?(database)
          database.to_s.empty? || database.to_s.match?(/:memory:|mode=memory/)
        end

        # Relative names are resolved the way Active Record does.
        def self.path(name)
          root = defined?(::Rails.root) && ::Rails.root ? ::Rails.root.to_s : Dir.pwd
          File.expand_path(name.to_s.delete_prefix('file:').sub(/\?.*\z/m, ''), root)
        end

        # An in-memory database has to stay open in the parent. The sqlite3 gem closes it in the
        # child, which is what we want, but warns about it.
        def self.expect_inherited_connections
          ::SQLite3::ForkSafety.suppress_warnings! if defined?(::SQLite3::ForkSafety)
        end

        # That is one in memory.
        def self.nameless?(_template) = false

        MIGRATIONS = %w[schema_migrations ar_internal_metadata schema_info].freeze
        # Those of a schema, as Rails sees it: none that belong to a virtual table.
        TABLES = "SELECT name FROM pragma_table_list WHERE schema = 'main' AND type = 'table' AND name NOT LIKE " \
                 "'sqlite\\_%' ESCAPE '\\'"

        # An in-memory database dies with its connection, so it is written to disk for the
        # workers. A file only needs its write-ahead log folded in.
        def prepare
          @template = snapshot if (@in_memory = self.class.memory?(@template))
          @source = path(@template)
          @connector.current { |session| session.rows('PRAGMA wal_checkpoint(TRUNCATE)') } unless @in_memory
          @identity = [self.class.name, File.realpath(@source)]
        end

        # The snapshot is this run's alone.
        def claim(*) = @in_memory || super

        # Of tables that belong to the app.
        def rows?
          @connector.current do |session|
            tables(session).any? { |table| session.rows("SELECT 1 FROM #{session.quote_name(table)} LIMIT 1").any? }
          end
        end

        def ready?(id)
          name = user_name(id)
          return true if place(name) == @source
          return false unless File.exist?(place(name))
          return current?(name) unless foreign?(place(name))

          begin
            check_complete(name)
          rescue ::ActiveRecord::StatementInvalid => e
            raise Error, <<~MESSAGE
              #{name}, which TEST_ENV_NUMBER names in database.yml, cannot be read: #{e.message.lines.first.chomp.chomp(':')}
              fast_rspec did not make it, so it leaves it as it is. Delete it, and it is copied from the test database.
            MESSAGE
          end
        end

        def provision(id) = copy(place(name(id)))

        # One that the parent deletes for a worker that is dead has only its mark to go by.
        def release(id)
          file = place(name(id))
          delete(file) if made.delete(id) || !foreign?(file)
        end

        def place(name = @template) = path(name)

        private

        # A URI's query stays at the end, where it does not change which file is meant.
        def clone_name(id, run)
          file, query = @template.split('?', 2)
          [Databases.clone_name(file, id, run), query].compact.join('?')
        end

        # Under a name of its own until it is whole: what is cut short must not pass for a database.
        # The checkpoint does nothing while another process reads the file; its log then still
        # holds the newest rows.
        def copy(target)
          refuse(target) if target == @source || foreign?(target)

          unfinished = "#{target}.fast_rspec"
          delete(unfinished)
          FileUtils.cp(@source, unfinished)
          if File.size?("#{@source}-wal")
            FileUtils.cp("#{@source}-wal", "#{unfinished}-wal")
            session(unfinished) { |session| session.rows('PRAGMA wal_checkpoint(TRUNCATE)') }
          end
          empty(unfinished) unless @rows
          File.binwrite(unfinished, MARK, MARK_AT) if File.binread(unfinished, 4, MARK_AT) == "\0\0\0\0"
          delete(target)
          File.rename(unfinished, target)
          delete(unfinished)
        end

        # An empty file is nobody's data.
        def foreign?(file) = File.size?(file) ? File.binread(file, 4, MARK_AT) != MARK : false

        def current?(name)
          contents = [@template, name].map { |database| session(database) { |session| contents(session) } }
          contents.uniq.one?
        rescue StandardError => e
          Isolation.debug("#{name} is made anew: #{e.message}")
          false
        end

        def contents(session)
          migrations = (MIGRATIONS & all_tables(session)).map { |table| "SELECT * FROM #{table} ORDER BY 1" }
          ['SELECT type, name, tbl_name, sql FROM sqlite_master ORDER BY 1, 2', 'PRAGMA user_version', *migrations]
            .map { |query| session.rows(query) }
        end

        def shape(session)
          tables = all_tables(session)
          queries = ["SELECT t.name, c.name FROM sqlite_master t, pragma_table_info(t.name) c WHERE t.type = 'table'"]
          versions = (MIGRATIONS - ['ar_internal_metadata']) & tables
          queries.concat(versions.map { |table| "SELECT '#{table}', t.* FROM #{table} t" })
          queries.flat_map { |query| session.rows(query) }
        end

        def all_tables(session) = session.rows(TABLES).flatten

        def tables(session) = all_tables(session) - MIGRATIONS

        # Ids start over as well.
        def empty(name)
          session(name) do |session|
            session.execute('PRAGMA foreign_keys = OFF')
            tables(session).each { |table| session.execute("DELETE FROM #{session.quote_name(table)}") }
            counted = session.rows("SELECT 1 FROM sqlite_master WHERE name = 'sqlite_sequence'").any?
            session.execute('DELETE FROM sqlite_sequence') if counted
          end
        end

        def delete(file) = FileUtils.rm_f(SIDE_FILES.map { |suffix| "#{file}#{suffix}" })

        def path(name) = self.class.path(name)

        def snapshot
          require 'tmpdir'
          directory = Dir.mktmpdir('fast_rspec')
          owner = Process.pid
          at_exit { FileUtils.rm_rf(directory) if Process.pid == owner }
          file = File.join(directory, 'memory_test.sqlite3')
          @connector.current { |session| session.execute("VACUUM INTO #{session.quote(file)}") }
          file
        end
      end
    end
  end
end
