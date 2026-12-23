# frozen_string_literal: true

module SimpleCov
  class SourceFile
    # Coverage's branch and method keys are arrays. In .resultset.json they are the `inspect` of
    # those arrays, which this reads back without evaluating anything.
    module KeyParser
      BRANCH = /\A\[:(\w+|"&\."), (\d+), (\d+), (\d+), (\d+), (\d+)\]\z/
      # Older files have the class without quotes.
      METHOD = /\A\[(?:"((?:[^"\\]|\\.)*)"|([^"].*?)), :(.+), (\d+), (\d+), (\d+), (\d+)\]\z/m

      module_function

      # [type, id, start_line, start_column, end_line, end_column]
      def parse_branch(key)
        # Spelled out: a report reads a hundred thousand of these.
        parse(key, BRANCH) { |m| [branch_type(m[1]), m[2].to_i, m[3].to_i, m[4].to_i, m[5].to_i, m[6].to_i] }
      end

      # [owner, name, start_line, start_column, end_line, end_column]
      def parse_method(key)
        parse(key, METHOD) do |match|
          quoted, bare, name, *numbers = match.captures
          [quoted&.gsub(/\\(.)/, '\1') || bare, name.delete_prefix('"').delete_suffix('"').to_sym, *numbers.map(&:to_i)]
        end
      end

      # `:"&."` is the one type that is not a plain word.
      def branch_type(text) = text == '"&."' ? :'&.' : text.to_sym

      # What `key.inspect` returns for a branch, in half the time.
      def dump_branch(key)
        return key unless key.is_a?(Array)

        type, id, start_line, start_column, end_line, end_column = key
        "[#{type.inspect}, #{id}, #{start_line}, #{start_column}, #{end_line}, #{end_column}]"
      end

      def parse(key, pattern)
        return key if key.is_a?(Array)

        match = pattern.match(key) || raise(ArgumentError, "unreadable coverage key #{key.inspect}")
        yield match
      end
    end
  end
end
