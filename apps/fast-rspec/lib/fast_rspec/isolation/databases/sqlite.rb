# frozen_string_literal: true

require 'fileutils'

module FastRspec
  module Isolation
    module Databases
      # A database is a file, so a clone is a copy of it: cheap enough to make afresh for every
      # run and to delete afterwards.
      class SQLite
        SIDE_FILES = ['', '-wal', '-shm', '-journal'].freeze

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

        # Those of a schema, as Rails sees it: none that belong to a virtual table.
        TABLES = "SELECT name FROM pragma_table_list WHERE schema = 'main' AND type = 'table' AND name NOT LIKE " \
                 "'sqlite\\_%' ESCAPE '\\' AND name NOT IN ('schema_migrations', 'ar_internal_metadata')"

        # Without `rows` a clone has the template's schema only.
        def initialize(connector, template, run = 1, rows: true)
          @connector = connector
          @template = template
          @run = run
          @rows = rows
          @owned = {}
        end

        # An in-memory database dies with its connection, so it is written to disk for the
        # workers. A file only needs its write-ahead log folded in.
        def prepare
          if self.class.memory?(@template)
            @source = @name = snapshot
          else
            @name = @template
            @source = path(@template)
            @connector.current { |session| session.rows('PRAGMA wal_checkpoint(TRUNCATE)') }
          end
        end

        # Of tables that belong to the app.
        def rows?
          @connector.current do |session|
            tables(session).any? { |table| session.rows("SELECT 1 FROM #{session.quote_name(table)} LIMIT 1").any? }
          end
        end

        # A URI's query stays at the end, where it does not change which file is meant.
        def provision(id)
          file, query = @name.split('?', 2)
          require 'tmpdir'
          @clone_directory ||= Dir.mktmpdir('fast_rspec-sqlite-')
          owner = Process.pid
          directory = @clone_directory
          at_exit { FileUtils.rm_rf(directory) if Process.pid == owner }
          clone = File.join(directory, File.basename(Databases.clone_name(file.delete_prefix('file:'), id, @run)))
          clone = "file:#{clone}" if file.start_with?('file:')
          name = [clone, query].compact.join('?')
          copy(path(name))
          empty(name) unless @rows
          name
        end

        def ensure_named(name)
          return if name == @template || File.exist?(path(name))

          copy(path(name))
          empty(name) unless @rows
        end

        def release(name)
          file = path(name)
          @owned.delete(file)
        end

        private

        # The checkpoint does nothing while another process reads the file; its log then still
        # holds the newest rows.
        def copy(target)
          raise Error, "#{target} would be #{@source} itself" if target == @source

          check_side_files(target)

          File.open(target, File::WRONLY | File::CREAT | File::EXCL, 0o600) do |file|
            @owned[target] = :main
            File.open(@source, 'rb') { |source| IO.copy_stream(source, file) }
          end
          return unless File.size?("#{@source}-wal")

          File.open("#{target}-wal", File::WRONLY | File::CREAT | File::EXCL, 0o600) do |file|
            File.open("#{@source}-wal", 'rb') { |source| IO.copy_stream(source, file) }
          end
          @owned[target] = :with_wal
        rescue StandardError
          @owned.delete(target)
          raise
        end

        def check_side_files(target)
          return unless SIDE_FILES.drop(1).any? { |suffix| File.exist?("#{target}#{suffix}") }

          raise Errno::EEXIST, "side file already exists for #{target}"
        end

        def tables(session) = session.rows(TABLES).flatten

        # Ids start over as well.
        def empty(name)
          @connector.session(name) do |session|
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
