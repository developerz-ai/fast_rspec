# frozen_string_literal: true

module WebMock
  module Util
    # RFC 6570 URI templates for stubs, for bundles without the addressable gem:
    #
    #   stub_request(:get, Addressable::Template.new('www.example.com/{id}{?page}'))
    class URITemplate
      class InvalidTemplateError < StandardError; end

      EXPRESSION = %r{\{([+#./;?&]?)([^{}]*)\}}
      VARIABLE = /\A([\w.%]+)(\*|:[1-9]\d{0,3})?\z/
      SIMPLE = '(?:[a-zA-Z0-9\-._~]|%\h\h|[^\x00-\x7F])'
      RESERVED = "(?:[a-zA-Z0-9\\-._~:/?#\\[\\]@!$&'()*+,;=]|%\\h\\h|[^\\x00-\\x7F])"

      # What an operator puts first and between variables, whether it writes `name=value`,
      # and what a value may contain.
      Operator = Struct.new(:lead, :joiner, :named, :chars)
      OPERATORS = {
        '' => Operator.new('', ',', false, SIMPLE),
        '+' => Operator.new('', ',', false, RESERVED),
        '#' => Operator.new('#', ',', false, RESERVED),
        '.' => Operator.new('.', '.', false, SIMPLE),
        '/' => Operator.new('/', '/', false, SIMPLE),
        ';' => Operator.new(';', ';', true, SIMPLE),
        '?' => Operator.new('?', '&', true, SIMPLE),
        '&' => Operator.new('&', '&', true, SIMPLE)
      }.freeze

      Match = Struct.new(:uri, :template, :mapping) do
        def variables = template.variables
        def [](name) = mapping[name.to_s]
      end

      attr_reader :pattern

      def initialize(pattern)
        @pattern = pattern.to_str.dup.freeze
      end

      def variables
        pattern.scan(EXPRESSION).flat_map { |_, list| parse_variables(list).map(&:first) }.uniq
      end

      def match(uri)
        found = regexp.match(uri.to_s)
        return unless found

        mapping = variables.to_h { |name| [name, nil] }
        @captures.zip(found.captures) do |(operator, list), text|
          mapping.merge!(values_from(OPERATORS.fetch(operator), parse_variables(list), text)) if text
        end
        Match.new(URI.parse(uri), self, mapping)
      end

      def extract(uri) = match(uri)&.mapping

      def expand(mapping)
        values = mapping.to_h.transform_keys(&:to_s)
        URI.parse(pattern.gsub(EXPRESSION) do
          expand_expression(OPERATORS.fetch(::Regexp.last_match(1)), parse_variables(::Regexp.last_match(2)), values)
        end)
      end

      def ==(other) = other.is_a?(self.class) && pattern == other.pattern
      alias eql? ==
      def hash = pattern.hash
      def inspect = "#<#{self.class} PATTERN:#{pattern}>"

      private

      def parse_variables(list)
        list.split(',').map do |spec|
          spec.match(VARIABLE)&.captures || raise(InvalidTemplateError, "Invalid template expression in #{pattern}")
        end
      end

      def regexp
        @regexp ||= begin
          @captures = []
          literals = pattern.split(EXPRESSION, -1)
          source = +''
          literals.each_slice(3) do |literal, operator, list|
            source << Regexp.escape(literal)
            source << expression_source(operator, list) if operator
          end
          Regexp.new("\\A#{source}\\z")
        end
      end

      def expression_source(operator, list)
        @captures << [operator, list]
        syntax = OPERATORS.fetch(operator)
        extra = "#{Regexp.escape(syntax.joiner)}=,"
        body = "((?:#{syntax.chars}|[#{extra}])*?)"
        syntax.lead.empty? ? body : "(?:#{Regexp.escape(syntax.lead)}#{body})?"
      end

      def values_from(syntax, variables, text)
        return named_values(syntax, variables, text) if syntax.named

        parts = variables.size == 1 && variables.first.last != '*' ? [text] : text.split(syntax.joiner, -1)
        variables.each_with_index.to_h do |(name, modifier), index|
          part = modifier == '*' ? parts[index..] : parts[index]
          [name, part.is_a?(Array) ? part.map { |value| Percent.decode(value) } : part && Percent.decode(part)]
        end
      end

      def named_values(syntax, variables, text)
        pairs = text.split(syntax.joiner).map { |pair| pair.split('=', 2) }
        variables.to_h do |name, modifier|
          values = pairs.filter_map { |key, value| Percent.decode(value.to_s) if key == name }
          [name, modifier == '*' ? values : values.first]
        end
      end

      def expand_expression(syntax, variables, values)
        parts = variables.filter_map do |name, modifier|
          value = values[name]
          expand_variable(syntax, name, modifier, value) unless value.nil? || value == []
        end
        parts.empty? ? '' : "#{syntax.lead}#{parts.join(syntax.joiner)}"
      end

      def expand_variable(syntax, name, modifier, value)
        list = Array(value).map { |element| encode(syntax, element, modifier) }
        if modifier == '*'
          list = list.map { |element| "#{name}=#{element}" } if syntax.named
          return list.join(syntax.joiner)
        end

        syntax.named ? "#{name}=#{list.join(',')}" : list.join(',')
      end

      def encode(syntax, value, modifier)
        text = value.to_s
        text = text[0, modifier[1..].to_i] if modifier&.start_with?(':')
        Percent.encode(text, syntax.chars == RESERVED ? %r{[^a-zA-Z0-9\-._~:/?#\[\]@!$&'()*+,;=%]}n : Percent::UNSAFE)
      end
    end
  end
end
