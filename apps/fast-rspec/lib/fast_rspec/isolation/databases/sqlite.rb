# frozen_string_literal: true

require 'digest'
require 'fileutils'
require 'securerandom'
require 'fast_rspec/isolation/databases/engine'

module FastRspec
  module Isolation
    module Databases
      # A database is a file, so a clone is a copy of it: cheap enough to make afresh for every
      # run and to delete afterwards.
      class SQLite < Engine
        # What belongs to a database. It is the first to go and the last to come: nobody is to find it without
        # its log.
        SUFFIXES = ['-wal', '-shm', '-journal', ''].freeze
        # Where a file's header has the id that an application may give the files it makes. Hardly any
        # does, so that is the place for the mark of a copy. The copy of a file that has one keeps it,
        # and passes for foreign.
        MARK_AT = 68
        NO_MARK = "\0\0\0\0".b.freeze

        def self.memory?(database)
          database.to_s.empty? || database.to_s.match?(/:memory:|mode=memory/)
        end

        # Whether every connection by this name gets a database of its own.
        def self.private?(database) = memory?(database) && !database.to_s.include?('cache=shared')

        # Whether connections by these names get the same database.
        def self.same?(name, other)
          [name, other].none? { |database| private?(database) } && memory?(name) == memory?(other) &&
            path(name) == path(other)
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
        def self.default_name(_connector) = ''

        # Good for this file by this name: another gets another number from the file system, and one that
        # got the number of a deleted file was born later. JRuby and TruffleRuby cannot tell when that was.
        def self.mark(file)
          born = begin
            File.birthtime(file).to_r
          rescue NotImplementedError, NoMethodError
            nil
          end
          Digest::SHA256.digest(['fast_rspec', File.basename(file), File.stat(file).ino, born].inspect)[0, 4]
        end

        def self.sign(session, file)
          session.execute("PRAGMA application_id = #{mark(file).unpack1('l>')}")
        end

        MIGRATIONS = %w[schema_migrations ar_internal_metadata schema_info].freeze
        # Those of a schema, as Rails sees it: none that belong to a virtual table.
        TABLES = "SELECT name FROM pragma_table_list WHERE schema = 'main' AND type = 'table' AND name NOT LIKE " \
                 "'sqlite\\_%' ESCAPE '\\'"

        # As opposed to those that a module makes up, which are in no such list.
        VIRTUAL = "SELECT name, sql FROM sqlite_master WHERE type = 'table' AND COALESCE(rootpage, 0) = 0"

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
            (tables(session) + session.rows(VIRTUAL).map(&:first)).any? do |table|
              session.rows("SELECT 1 FROM #{session.quote_name(table)} LIMIT 1").any?
            end
          end
        end

        def ready?(id)
          name = user_name(id)
          file = place(name)
          return true if file == @source
          return @alone == false ? missing_beside_another_run(name) : false unless File.exist?(file)
          return current?(name) if @alone && !foreign?(file)

          begin
            check_complete(name, foreign?(file))
          rescue ::ActiveRecord::StatementInvalid => e
            raise Error, <<~MESSAGE
              #{name}, which TEST_ENV_NUMBER names in database.yml, cannot be read: #{e.message.lines.first.chomp.chomp(':')}
              fast_rspec did not make it, so it leaves it as it is. Delete it, and it is copied from the test database.
            MESSAGE
          end
        end

        def provision(id)
          file = place(name(id))
          copy(file)
          (@made ||= {})[file] = self.class.mark(file)
        end

        # The mark in the file is all that the parent has to go by, which deletes those of dead workers.
        def release(id)
          file = place(name(id))
          remove(file) if File.exist?(file) && ours?(file)
        end

        def place(name = @template) = path(name)

        private

        # A URI's query stays at the end, where it does not change which file is meant.
        def clone_name(id, run)
          file, query = @template.split('?', 2)
          [Databases.clone_name(file, id, run), query].compact.join('?')
        end

        # In a directory of its own until it is whole: what is cut short must not pass for a database. The
        # checkpoint does nothing while another process reads the file; its log then still holds the
        # newest rows.
        def copy(target)
          refuse(target) if target == @source || foreign?(target)

          unfinished = own_directory(target)
          Runs.begin(identity, directory = File.dirname(unfinished))
          FileUtils.cp(@source, unfinished)
          if File.size?("#{@source}-wal")
            FileUtils.cp("#{@source}-wal", "#{unfinished}-wal")
            session(unfinished) { |session| session.rows('PRAGMA wal_checkpoint(TRUNCATE)') }
          end
          empty(unfinished) unless @rows
          marked = File.binread(unfinished, 4, MARK_AT) != NO_MARK
          File.binwrite(unfinished, self.class.mark(unfinished), MARK_AT) unless marked
          publish(unfinished, target)
        ensure
          clear([directory, unfinished]) if directory
        end

        # Fails if there is anything by the name. Returns the file's place in it, which is recorded first: see
        # `clear` for what happens if this run is killed. The directory is recorded once all in it may go.
        def own_directory(file)
          directory = "#{file}.fast_rspec_#{SecureRandom.hex(8)}"
          File.join(directory, File.basename(file)).tap do |inside|
            Runs.begin(identity, inside)
            FileUtils.mkdir_p(File.dirname(file)) # `db/test<%= ENV['TEST_ENV_NUMBER'] %>/primary.sqlite3`, say
            Dir.mkdir(directory, 0o700)
          end
        end

        # In place of a copy of ours. Whoever has made a database there since then keeps it: unlike a rename, a
        # link fails if there is a file.
        def publish(unfinished, target)
          remove(target)
          link(unfinished, target)
        rescue Errno::EEXIST
          raise Error, "#{target} was made by something else just now, another run perhaps. It is left as it is."
        end

        # Some file systems have no links. What is written to the new file before the rename is lost there.
        def link(file, name)
          File.link(file, name)
        rescue Errno::EEXIST
          raise
        rescue SystemCallError, NotImplementedError
          File.new(name, File::WRONLY | File::CREAT | File::EXCL).close
          File.rename(file, name)
        end

        # Somebody may have made a database by this name since `foreign?` was asked. So nothing is deleted there:
        # what there is goes to a place where nobody else comes by, and is looked at then. If a file has come in
        # its place meanwhile, the log may be that one's. What is not ours is put back.
        def remove(file)
          aside = own_directory(file)
          there = SUFFIXES.reverse.select do |suffix|
            File.rename("#{file}#{suffix}", "#{aside}#{suffix}")
          rescue Errno::ENOENT
            false
          end
          ours = ours?(file, aside) && !File.exist?(file)
          there.reverse_each { |suffix| link("#{aside}#{suffix}", "#{file}#{suffix}") } unless ours
          Runs.begin(identity, File.dirname(aside)) # not before: it had what may be somebody else's
          clear([File.dirname(aside), aside])
          refuse(file) unless ours
        end

        # A worker also knows its own copy of a file with an id.
        def ours?(file, at = file) = !foreign?(at) || (@made&.key?(file) && @made[file] == self.class.mark(at))

        # Directories, which come before what is in them, go with all they have. A file without its directory
        # may be anybody's: a killed run has moved it there, and maybe not looked at it.
        def clear(paths)
          paths.sort.each do |path|
            path.match?(/\.fast_rspec_\h{16}\z/) ? FileUtils.rm_rf(path) : delete_ours(path)
            Runs.finish(identity, path)
          end
          paths.clear
        end

        # The file itself last: it has the mark.
        def delete_ours(file)
          directory = File.dirname(file)
          return unless File.directory?(directory)

          SUFFIXES.each { |suffix| FileUtils.rm_f("#{file}#{suffix}") } unless foreign?(file)
          return Dir.rmdir(directory) if Dir.empty?(directory)

          Runner.say("a run that was killed has moved #{File.basename(file)} to #{directory}. Nothing tells that " \
                     'fast_rspec made it, so it stays there.')
        end

        # An empty file has no data, unless something is being written there. A connection to a clone that has been
        # deleted leaves one: were that foreign, all later runs would have to take other names. SQLite tells
        # whoever has it open that it is gone.
        def foreign?(file)
          return File.binread(file, 4, MARK_AT) != self.class.mark(file) if File.size?(file)

          SUFFIXES.any? { |suffix| File.size?("#{file}#{suffix}") }
        end

        def advice
          return super if File.binread(@source, 4, MARK_AT) == NO_MARK

          "#{@template} has an application_id of its own, and that is where fast_rspec marks its copies. So nothing " \
            'tells whether this is one, and it is left as it is. Delete it, and a new copy is made.'
        end

        def foreign(files) = files.select { |file| foreign?(file) }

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

        def versions(session)
          tables = (MIGRATIONS - ['ar_internal_metadata']) & all_tables(session)
          tables.flat_map { |table| session.rows("SELECT '#{table}', t.* FROM #{table} t") }
        end

        def columns(session)
          session.rows("SELECT t.name, c.name FROM sqlite_master t, pragma_table_info(t.name) c WHERE t.type = 'table'")
        end

        def all_tables(session) = session.rows(TABLES).flatten

        def tables(session) = all_tables(session) - MIGRATIONS

        # Ids start over as well. Triggers would log what is deleted, or look for it in a search index. An app may
        # give every connection some of its own, and attach other databases, where those can write: hence `main`.
        def empty(name)
          session(name) do |session|
            session.execute('PRAGMA foreign_keys = OFF')
            session.execute('BEGIN')
            drop_triggers(session, 'temp')
            triggers = drop_triggers(session, 'main')
            renewing_virtual_tables(session) do |kept|
              emptied = tables(session).reject { |table| table.start_with?(*kept) }
              emptied.each { |table| session.execute("DELETE FROM main.#{session.quote_name(table)}") }
            end
            counted = session.rows("SELECT 1 FROM main.sqlite_master WHERE name = 'sqlite_sequence'").any?
            session.execute('DELETE FROM main.sqlite_sequence') if counted
            triggers.each { |sql| session.execute(sql) }
            session.execute('COMMIT')
          end
        end

        # Returns their SQL, in the order in which they were made. Those in `temp` end with the connection anyway.
        def drop_triggers(session, schema)
          master = schema == 'temp' ? 'sqlite_temp_master' : 'main.sqlite_master'
          triggers = session.rows("SELECT name, sql FROM #{master} WHERE type = 'trigger' ORDER BY rowid")
          triggers.map do |name, sql|
            session.execute("DROP TRIGGER #{schema}.#{session.quote_name(name)}")
            sql
          end
        end

        # A virtual table (FTS, R*Tree) keeps its rows in tables of its own, and many do not let them be
        # deleted. The block gets to see the others, and how the names begin of what belongs to one that
        # has to stay, as its module is not there.
        def renewing_virtual_tables(session)
          virtual = session.rows(VIRTUAL).to_h
          dropped = virtual.select do |table, _sql|
            session.execute("DROP TABLE main.#{session.quote_name(table)}")
            true
          rescue StandardError => e
            Isolation.debug("#{table} keeps its rows: #{e.message}")
            false
          end
          yield (virtual.keys - dropped.keys).map { |table| "#{table}_" }
          dropped.each_value { |sql| session.execute(sql) }
        end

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
