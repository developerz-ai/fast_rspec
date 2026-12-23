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

          directory = own_directory(target)
          Runs.begin(identity, directory)
          unfinished = File.join(directory, File.basename(target))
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
          clear([directory]) if directory
        end

        # Fails if there is anything by the name, so all that is in it is ours. It is recorded after that, or the
        # next run might delete somebody else's. One that is killed in between leaves it empty.
        def own_directory(file) = "#{file}.fast_rspec_#{SecureRandom.hex(8)}".tap { |path| Dir.mkdir(path, 0o700) }

        # A file that may have been replaced after `foreign?` looked at it is moved aside first, never
        # unlinked. Its mark is checked at the new name, then an exclusive link either wins the name or
        # leaves the file that appeared there alone and puts ours back. The moving and linking happen
        # in a directory reserved for this attempt; no other run writes there.
        def publish(unfinished, target)
          directory = own_directory(target)
          Runs.begin(identity, directory)
          aside = File.join(directory, File.basename(target))
          held = SUFFIXES.reverse.filter_map do |suffix|
            File.rename("#{target}#{suffix}", "#{aside}#{suffix}")
          rescue Errno::ENOENT
            false
          end
          ours = !held.empty? && ours?(target, aside)
          restore(held, aside, target)
          ours ? publish_over_ours(unfinished, aside, held, target) : link(unfinished, target)
        rescue Errno::EEXIST
          raise Error, "#{target} was made by something else just now, another run perhaps. It is left as it is."
        ensure
          clear([directory]) if directory
        end

        # A link fails when the name is taken, which is how a file made since `foreign?` is left alone.
        # Where links are not supported, an empty placeholder is made exclusively first: the rename
        # that follows still loses to a file made by someone else.
        def link(file, name)
          File.link(file, name)
        rescue SystemCallError, NotImplementedError
          File.new(name, File::WRONLY | File::CREAT | File::EXCL).close
          File.rename(file, name)
        end

        def restore(held, aside, target)
          held.reverse_each { |suffix| link("#{aside}#{suffix}", "#{target}#{suffix}") }
        end

        # The old copy is ours and was moved aside. Put it back only if nothing has taken a name in
        # the meantime, and make the new copy appear through an exclusive link so a file made by
        # somebody else in between cannot be replaced.
        def publish_over_ours(unfinished, aside, held, target)
          held.each { |suffix| File.delete("#{aside}#{suffix}") }
          link(unfinished, target)
        rescue Errno::EEXIST
          restore(held, aside, target)
          raise
        end

        # Looks at it where nobody else comes by, so that nothing is deleted that it has not looked at.
        def remove(file)
          aside = File.join(directory = own_directory(file), File.basename(file))
          there = SUFFIXES.reverse.select do |suffix|
            File.rename("#{file}#{suffix}", "#{aside}#{suffix}")
          rescue Errno::ENOENT
            false
          end
          ours = ours?(file, aside)
          there.reverse_each { |suffix| link("#{aside}#{suffix}", "#{file}#{suffix}") } unless ours
          Runs.begin(identity, directory) # not before: it had what may be somebody else's
          clear([directory])
          refuse(file) unless ours
        end

        # A worker also knows its own copy of a file with an id.
        def ours?(file, at = file) = !foreign?(at) || (@made&.key?(file) && @made[file] == self.class.mark(at))

        def clear(directories)
          directories.each do |directory|
            FileUtils.rm_rf(directory)
            Runs.finish(identity, directory)
          end
          directories.clear
        end

        # An empty file is nobody's data, unless something is being written there.
        def foreign?(file)
          return File.binread(file, 4, MARK_AT) != self.class.mark(file) if File.size?(file)

          SUFFIXES.any? { |suffix| File.size?("#{file}#{suffix}") }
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

        # Ids start over as well. Triggers would log what is deleted, or look for it in a search index.
        def empty(name)
          session(name) do |session|
            session.execute('PRAGMA foreign_keys = OFF')
            session.execute('BEGIN')
            triggers = session.rows("SELECT name, sql FROM sqlite_master WHERE type = 'trigger' ORDER BY rowid").to_h
            triggers.each_key { |trigger| session.execute("DROP TRIGGER #{session.quote_name(trigger)}") }
            renewing_virtual_tables(session) do |kept|
              emptied = tables(session).reject { |table| table.start_with?(*kept) }
              emptied.each { |table| session.execute("DELETE FROM #{session.quote_name(table)}") }
            end
            counted = session.rows("SELECT 1 FROM sqlite_master WHERE name = 'sqlite_sequence'").any?
            session.execute('DELETE FROM sqlite_sequence') if counted
            triggers.each_value { |sql| session.execute(sql) }
            session.execute('COMMIT')
          end
        end

        # A virtual table (FTS, R*Tree) keeps its rows in tables of its own, and many do not let them be
        # deleted. The block gets to see the others, and how the names begin of what belongs to one that
        # has to stay, as its module is not there.
        def renewing_virtual_tables(session)
          virtual = session.rows(VIRTUAL).to_h
          dropped = virtual.select do |table, _sql|
            session.execute("DROP TABLE #{session.quote_name(table)}")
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
