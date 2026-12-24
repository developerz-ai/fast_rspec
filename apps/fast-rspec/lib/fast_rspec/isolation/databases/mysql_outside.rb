# frozen_string_literal: true

require 'fast_rspec/isolation/databases/mysql_objects'

module FastRspec
  module Isolation
    module Databases
      # What a MySQL database has that leads out of it. In a copy it leads to the same place as in the template, and
      # nothing there is ours: it is not counted, deleted or copied, and no copy changes it by itself.
      module MysqlOutside
        # Engines that keep the rows of a table in its own database. With any other they may be somebody else's: in
        # tables of another database (MERGE), on another server (FEDERATED, SPIDER), in a file (CONNECT). What is not
        # known here counts as one of those.
        LOCAL_ENGINES = %w[InnoDB MyISAM Aria MEMORY CSV ARCHIVE BLACKHOLE ROCKSDB TokuDB Mroonga Columnstore
                           ndbcluster].freeze
        WITH_OWN_ROWS = "#{MysqlObjects::OF_BASE_TABLES} AND engine IN ('#{LOCAL_ENGINES.join("', '")}') " \
                        'ORDER BY 1'.freeze

        # What the tables have that a MERGE table shows as its own.
        UNION = /^\) ENGINE=MRG_MyISAM\b.* UNION=\((.*)\)/i
        IN_UNION = /\G,?(?:`((?:[^`]|``)*)`\.)?`(?:[^`]|``)*`/

        # Everybody may read there, and nothing can be changed.
        SYSTEM = %w[information_schema performance_schema sys].freeze
        ENABLED = / ON COMPLETION (?:NOT )?PRESERVE\K ENABLE/

        private

        # Names of tables. Those of the migrations' are in here, too.
        def with_own_rows(session) = session.rows(WITH_OWN_ROWS).flatten

        # Once, by the parent.
        def mention_what_is_outside
          shared = @items['TABLE'].select { |item| @elsewhere.include?(item.name) && !merges_clones?(item) }
          if shared.any?
            warn("fast_rspec: workers share the rows of #{shared.map(&:name).join(', ')} in #{@template}, whose " \
                 'storage engine keeps them somewhere else. They are neither copied nor deleted.')
          end
          return unless @items['EVENT'].any? { |event| event.sql.match?(ENABLED) } && events_lead_out?

          warn("fast_rspec: events are switched off in the workers' copies of #{@template}, for something in it " \
               'leads to another database, which every copy would change as well.')
        end

        # Every worker has those rows in tables of its own.
        def merges_clones?(table)
          union = table.sql[UNION, 1] or return false
          databases = union.scan(IN_UNION).flatten.compact.map { |name| place(name.gsub('``', '`')) }
          (databases - @siblings.map(&:place)).empty?
        end

        # Events go on in a copy, also when no run does. One may call a procedure, or fire a trigger, so it takes
        # nothing at all here that names another database of this server.
        def events_lead_out?
          return @events_lead_out unless @events_lead_out.nil?

          others = Regexp.union(@marks.keys - @siblings.map(&:place) - SYSTEM)
          name = /(?<![\w$])#{others}[`"]?\s*\./
          code = @items.values_at('FUNCTION', 'PROCEDURE', 'VIEW', 'TRIGGER', 'EVENT').flatten
          @events_lead_out = @items['TABLE'].any? { |item| @elsewhere.include?(item.name) && !merges_clones?(item) } ||
                             code.any? { |item| (@folds_case ? item.sql.downcase : item.sql).match?(name) }
        end

        # What the copy is made with.
        def confined(item) = item.kind == 'EVENT' && events_lead_out? ? item.sql.sub(ENABLED, ' DISABLE') : item.sql

        # A user without the right to make triggers is not told of those that are there. They would fire all the same
        # when rows are deleted and copied, and in the name of whoever made them. So a copy that has its mark from
        # another account goes, and they with it.
        def mark_of_this_user(session, name)
          mark = own_mark(session, name) or return
          others = session.rows(<<~SQL).any?
            SELECT 1 FROM information_schema.routines WHERE routine_schema = #{session.quote(name)}
              AND routine_name = '#{MysqlObjects::MARK}' AND definer <> CURRENT_USER()
          SQL
          return mark unless others

          drop(session, name)
          nil
        end
      end
    end
  end
end
