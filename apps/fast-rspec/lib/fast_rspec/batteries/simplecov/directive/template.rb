# frozen_string_literal: true

module SimpleCov
  module Directive
    # The Ruby in an ERB, Haml or Slim template, everything else blanked out, so that comments can
    # be looked for in it. Every character stays on its line.
    module Template
      ERB = /<%%|<%(?<kind>#|==?|-)?(?<code>.*?)(?<close>-?%>)/m
      # What stands before the Ruby of a line: a mark for code or output, maybe behind a tag.
      HAML = /\A(?:[!&]?[-=~]|[%.#][\w:.#-]*(?:\{[^{}]*\}|\([^()]*\)|\[[^\[\]]*\])*[<>]*[!&]?[=~])/
      SLIM = /\A(?:-|(?:[\w.#-]+\s*)?={1,2}[<>']*)(?=\s)/
      private_constant :ERB, :HAML, :SLIM

      module_function

      def template?(filename) = %w[.erb .haml .slim].include?(File.extname(filename))

      def ruby_lines(filename, lines)
        case File.extname(filename)
        when '.erb' then erb(lines.map { |line| "#{line.chomp}\n" }.join).lines
        when '.haml' then indented(lines) { |text| haml(text) }
        when '.slim' then indented(lines) { |text| slim(text) }
        else lines
        end
      rescue ArgumentError, EncodingError
        lines # not valid in its encoding
      end

      def erb(source)
        ruby = +''
        until source.empty?
          before, tag, source = source.partition(ERB)
          ruby << blank(before) << (tag.empty? ? '' : erb_tag(ERB.match(tag)))
        end
        ruby
      end

      # A tag ends its statement, so two on a line stay apart.
      def erb_tag(tag)
        return blank(tag[0]) unless tag[:code]
        return "  ##{tag[:code].gsub("\n", "\n#")}#{blank(tag[:close])}" if tag[:kind] == '#'

        "#{blank("<%#{tag[:kind]}")}#{tag[:code]};#{blank(tag[:close][1..])}"
      end

      # A line decides what the lines indented below it are: more of a comment, Ruby or text.
      def indented(lines)
        nested = depth = nil
        lines.map do |line|
          indent = line[/\A[ \t]*/]
          text = "#{line[indent.size..].chomp}\n"
          next nested_line(nested, "#{indent}#{text}") if nested && (text == "\n" || indent.size > depth)

          ruby, nested = yield text
          depth = indent.size
          "#{indent}#{ruby}"
        end
      end

      def nested_line(kind, line)
        case kind
        when :comment then line == "\n" ? line : "##{line[1..]}"
        when :ruby then line
        else blank(line)
        end
      end

      def haml(text)
        return [" ##{text[2..]}", :comment] if text.start_with?('-#')
        return [blank(text), text.match?(/\A:ruby\s*\z/) ? :ruby : :text] if text.start_with?(':')

        [code(text, HAML), nil]
      end

      def slim(text)
        return ["##{text[1..]}", :comment] if text.start_with?('/')
        return [blank(text), text.start_with?('ruby:') ? :ruby : :text] if text.match?(/\A\w+:\s*\z/)

        [code(text, SLIM), nil]
      end

      def code(text, mark)
        mark = text[mark]
        mark ? "#{blank(mark)}#{text[mark.size..]}" : blank(text)
      end

      def blank(text) = text.gsub(/[^\n]/, ' ')
    end
  end
end
