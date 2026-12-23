# frozen_string_literal: true

require 'strscan'

module FastRspec
  module Isolation
    module Databases
      # Finds where the SQL of a view, routine or trigger names a database of the run: its own, or
      # another that is cloned with it. The server quotes that name in a view and keeps a routine or
      # trigger as its author wrote it. One that is missed makes a worker write into the template, so
      # the SQL is read token by token.
      class MysqlDefinition
        SPACE = %r{\s+|/\*.*?(?:\*/|\z)|\#[^\n]*|--(?=\s|\z)[^\n]*}m
        # What is in `/*!80000 ... */`, or MariaDB's `/*M! ... */`, is code to some servers only.
        CONDITIONAL = %r{\A/\*M?!}
        WORD = /(?:[\w$]|[^\x00-\x7F])+/
        VARIABLE = /@+[\w$.]*/

        # `name` is set where the text is an identifier: without its quotes, in the case that counts.
        Token = Struct.new(:text, :name, :string)
        OUTSIDE = Token.new('').freeze

        # `clones` are the names, quoted, that take the place of the databases'. `modes` is the sql_mode
        # the SQL was written under, which decides what quotes and backslashes mean. What the server
        # itself has written, as it does the definition of a table, holds no riddles: that need not be `strict`.
        def initialize(clones, modes: '', folds_case: false, strict: true)
          @folds_case = folds_case
          @strict = strict
          @clones = clones.transform_keys { |database| fold(database) }
          @mention = /(?<![\w$]|[^\x00-\x7F])(?:#{Regexp.union(@clones.keys).source})(?![\w$]|[^\x00-\x7F])/
          escapes = !modes.include?('NO_BACKSLASH_ESCAPES')
          name_quotes, string_quotes = modes.include?('ANSI_QUOTES') ? [%w[` "], %w[']] : [%w[`], %w[' "]]
          @quoted_name = Regexp.union(name_quotes.map { |quote| /#{quote}(?:[^#{quote}]|#{quote * 2})*#{quote}/ })
          @string = Regexp.union(string_quotes.map do |quote|
            /#{quote}(?:#{escapes ? "[^#{quote}\\\\]|\\\\." : "[^#{quote}]"}|#{quote * 2})*#{quote}/m
          end)
        end

        # The SQL with the clones in place of the databases.
        def requalify(sql)
          return sql unless @strict || fold(sql).match?(@mention)

          tokens = tokenize(sql)
          check_text(sql, tokens) if @strict
          code = tokens.reject { |token| token.text.match?(/\A#{SPACE}/o) }
          @clones.each_key.flat_map { |database| qualifiers(code, database) }
                 .each { |token| token.text = @clones.fetch(token.name) }
          tokens.map(&:text).join
        end

        private

        def fold(name) = @folds_case ? name.downcase : name

        # A string may be SQL that something prepares: this routine, one that it calls, or one in another
        # database. That would run against the template, so no name must be in any, nor in all of
        # them put together.
        def check_text(sql, tokens)
          if tokens.any? { |token| token.text.match?(CONDITIONAL) } && (name = mentioned(sql))
            refuse("has a /*! comment and names #{name}", 'Take the comment out')
          end

          strings = tokens.select(&:string).map { |token| token.text[1..-2] }
          [*strings, strings.join].each do |text|
            next unless (name = mentioned(text))

            refuse("names #{name} in a string, which may be SQL to run", 'Leave it out there, or write DATABASE()')
          end
        end

        # In any spelling: a string inside a string is escaped twice, and each may have a sql_mode of
        # its own. So this takes off one layer after the other and looks at all of them. Case is for
        # the end: `\Z` is a control character, `\z` a z.
        def mentioned(text)
          name = fold(text)[@mention]
          return name if name

          plain = text.gsub(/\\.|(['"`])\1/m) do |pair|
            next pair[0] unless pair.start_with?('\\')

            '0bnrtZ'.include?(pair[1]) ? ' ' : pair[1]
          end
          mentioned(plain) if plain != text
        end

        # A table, a column, an alias or a parameter may be called like the database. Which of them a
        # dot follows takes a parser to tell, and a wrong guess ends in the template: so none is made.
        def qualifiers(code, database)
          mentions = [OUTSIDE, *code, OUTSIDE].each_cons(3).select do |before, token, after|
            token.name == database && !account?(before, after)
          end
          qualified, others = mentions.partition { |before, _, after| before.text != '.' && after.text == '.' }
          if @strict && qualified.any? && others.any?
            refuse("also uses the name #{database} for a table, a column, an alias or a parameter", 'Rename that one')
          end
          qualified.map { |_, token| token }
        end

        # `user`@`host`, as in DEFINER.
        def account?(before, after) = before.text == '@' || after.text.start_with?('@')

        def refuse(reason, remedy)
          raise Error, "cannot clone #{@clones.keys.join(', ')}: a view, trigger, routine or event there #{reason}. " \
                       "#{remedy}, or disable the isolation with FAST_RSPEC_DISABLE=databases."
        end

        def tokenize(sql)
          scanner = StringScanner.new(sql)
          tokens = []
          tokens << next_token(scanner) until scanner.eos?
          tokens
        end

        def next_token(scanner)
          if (text = scanner.scan(SPACE) || scanner.scan(VARIABLE)) then Token.new(text)
          elsif (text = scanner.scan(@string)) then Token.new(text, nil, true)
          elsif (text = scanner.scan(@quoted_name)) then Token.new(text, fold(text[1..-2].gsub(text[0] * 2, text[0])))
          elsif (text = scanner.scan(WORD)) then Token.new(text, fold(text))
          else Token.new(scanner.getch)
          end
        end
      end
    end
  end
end
