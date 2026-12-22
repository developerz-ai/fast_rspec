# frozen_string_literal: true

require 'English'

module FastRspec
  module Isolation
    module Databases
      # Finds where the SQL of a view, routine or trigger names its own database. The server quotes
      # that name in a view and keeps a routine or trigger as its author wrote it: with quotes or
      # without, with spaces around the dot, in any case the server takes for the same. Strings,
      # comments and other quoted names may contain the same characters and are left alone.
      class MysqlDefinition
        COMMENTS = ['/\*(?!!).*?\*/', '\#[^\n]*', '--(?=\s)[^\n]*'].freeze
        QUOTED_NAME = '`[^`]*`'

        # `modes` is the sql_mode the SQL was written under, which decides what quotes mean.
        def initialize(database, modes: '', folds_case: false)
          ansi = modes.include?('ANSI_QUOTES')
          character = modes.include?('NO_BACKSLASH_ESCAPES') ? '[^%s]' : '(?:[^%s\\\\]|\\\\.)'
          strings = (ansi ? ["'"] : ["'", '"']).map { |quote| "#{quote}#{format(character, quote)}*#{quote}" }
          names = ["`#{database}`", database, ("\"#{database}\"" if ansi)].compact.map { |name| Regexp.escape(name) }
          @pattern = Regexp.new("(?<![\\w$.@`])(?<qualifier>(?:#{names.join('|')})\\s*\\.\\s*)|" \
                                "#{[*strings, QUOTED_NAME, *COMMENTS].join('|')}",
                                Regexp::MULTILINE | (folds_case ? Regexp::IGNORECASE : 0))
        end

        def requalify(sql, qualifier)
          sql.gsub(@pattern) { $LAST_MATCH_INFO[:qualifier] ? qualifier : $LAST_MATCH_INFO[0] }
        end
      end
    end
  end
end
