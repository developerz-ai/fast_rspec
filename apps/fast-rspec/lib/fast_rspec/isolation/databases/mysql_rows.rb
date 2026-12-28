# frozen_string_literal: true

module FastRspec
  module Isolation
    module Databases
      # Which tables of a clone have rows, and how these give way to those of the template.
      module MysqlRows
        # Rows that are quicker deleted than a table is truncated, which takes several writes to disk.
        FEW = 1000

        private

        def row_counts(session, tables)
          counts = union(session, tables) do |table|
            some = "SELECT 1 FROM #{session.quote_name(table)} LIMIT #{FEW + 1}"
            "SELECT #{session.quote(table)}, COUNT(*) FROM (#{some}) some_rows"
          end
          counts.to_h.select { |_table, count| count.positive? }
        end

        def copy_rows(session)
          few, many = @used.partition { |_table, count| count <= FEW }.map { |tables| tables.map(&:first) }
          many.each do |table|
            session.execute("TRUNCATE TABLE #{session.quote_name(table)}")
            @next_ids[table] = 1
          end
          transactional = @items['TABLE'].select(&:transactional?).map(&:name)
          replace_rows(session, few - transactional, @copied - transactional)
          session.execute('START TRANSACTION')
          replace_rows(session, few & transactional, @copied & transactional)
          session.execute('COMMIT')
          restart(session)
        end

        def replace_rows(session, old, new)
          old.each { |table| session.execute("DELETE FROM #{session.quote_name(table)}") }
          new.each { |table| copy_table(session, table) }
        end

        # A serial run does not get back the ids that transactions used up before they were rolled back,
        # and it would take a write to disk for every table. So one without rows may be ahead.
        def restart(session)
          @items['TABLE'].each do |item|
            next if @elsewhere.include?(item.name)

            present = @next_ids.fetch(item.name, item.next_id)
            next if present == item.next_id || (present > item.next_id && !@used.key?(item.name))

            session.execute("ALTER TABLE #{session.quote_name(item.name)} AUTO_INCREMENT = #{item.next_id}")
          end
          @items['SEQUENCE'].each do |item|
            session.execute("ALTER SEQUENCE #{session.quote_name(item.name)} RESTART #{@sequences&.fetch(item.name)}")
          end
        end

        def copy_table(session, table)
          target = session.quote_name(table)
          session.execute("INSERT INTO #{target} (#{@columns.fetch(table)}) " \
                          "SELECT #{@columns.fetch(table)} FROM #{session.quote_name(@template)}.#{target}")
        end

        def columns_to_copy(session, table)
          session.rows(<<~SQL).flatten.map { |column| session.quote_name(column) }.join(', ')
            SELECT column_name FROM information_schema.columns
            WHERE table_schema = database() AND table_name = #{session.quote(table)}
              AND COALESCE(generation_expression, '') = '' ORDER BY ordinal_position
          SQL
        end
      end
    end
  end
end
