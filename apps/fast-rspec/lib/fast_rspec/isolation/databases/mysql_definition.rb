# frozen_string_literal: true

require 'strscan'

module FastRspec
  module Isolation
    module Databases
      # Finds where the SQL of a view, routine or trigger names its own database. The server quotes
      # that name in a view and keeps a routine or trigger as its author wrote it. One that is missed
      # makes a worker write into the template, so the SQL is read token by token.
      class MysqlDefinition
        SPACE = %r{\s+|/\*(?!!).*?\*/|\#[^\n]*|--(?=\s|\z)[^\n]*}m
        WORD = /(?:[\w$]|[^\x00-\x7F])+/
        VARIABLE = /@+[\w$.]*/

        # `name` is set where the text is an identifier: without its quotes, in the case that counts.
        Token = Struct.new(:text, :name)
        OUTSIDE = Token.new.freeze

        # The names a database has: of tables and views, of routines, of columns.
        Names = Struct.new(:tables, :routines, :columns)

        # `modes` is the sql_mode the SQL was written under, which decides what quotes and backslashes
        # mean. A server may fold the case of databases and tables; it always does of the others.
        def initialize(database, names, modes: '', folds_case: false)
          @folds_case = folds_case
          @database = fold(database)
          @tables = names.tables.map { |name| fold(name) }
          @routines = names.routines.map(&:downcase)
          @columns = names.columns.map(&:downcase)
          escapes = !modes.include?('NO_BACKSLASH_ESCAPES')
          name_quotes, string_quotes = modes.include?('ANSI_QUOTES') ? [%w[` "], %w[']] : [%w[`], %w[' "]]
          @quoted_name = Regexp.union(name_quotes.map { |quote| /#{quote}(?:[^#{quote}]|#{quote * 2})*#{quote}/ })
          @string = Regexp.union(string_quotes.map do |quote|
            escapes ? /#{quote}(?:[^#{quote}\\]|\\.)*#{quote}/m : /#{quote}[^#{quote}]*#{quote}/
          end)
        end

        # The SQL with another database, quoted, in place of its own.
        def requalify(sql, name)
          tokens = tokenize(sql)
          qualifiers(tokens.reject { |token| token.text.match?(/\A#{SPACE}/o) }).each { |token| token.text = name }
          tokens.map(&:text).join
        end

        private

        def fold(name) = @folds_case ? name.downcase : name

        # An alias, a parameter or a column may be called like the database. Then what follows the
        # dot has to tell which of them is meant.
        def qualifiers(code)
          mentions = [OUTSIDE, *code, OUTSIDE, OUTSIDE].each_cons(4).select do |before, token|
            token.name == @database && before.text != '.'
          end
          qualified, others = mentions.partition { |_, _, dot| dot.text == '.' }
          qualified = qualified.select { |*, object| of_the_database?(object) } if others.any?
          qualified.map { |_, token| token }
        end

        def of_the_database?(object)
          return false if object.text == '*'

          name = object.name.to_s
          column = @columns.include?(name.downcase)
          return !column if column ^ (@tables.include?(name) || @routines.include?(name.downcase))

          raise Error, "cannot clone #{@database}: a view, trigger or routine also calls something else " \
                       "#{@database}, and #{@database}.#{object.text} could be meant either way. Rename that alias, " \
                       'parameter or column, or disable the isolation with FAST_RSPEC_DISABLE=databases.'
        end

        def tokenize(sql)
          scanner = StringScanner.new(sql)
          tokens = []
          tokens << next_token(scanner) until scanner.eos?
          tokens
        end

        def next_token(scanner)
          if (text = scanner.scan(SPACE) || scanner.scan(@string) || scanner.scan(VARIABLE)) then Token.new(text)
          elsif (text = scanner.scan(@quoted_name)) then Token.new(text, fold(text[1..-2].gsub(text[0] * 2, text[0])))
          elsif (text = scanner.scan(WORD)) then Token.new(text, fold(text))
          else Token.new(scanner.getch)
          end
        end
      end
    end
  end
end
