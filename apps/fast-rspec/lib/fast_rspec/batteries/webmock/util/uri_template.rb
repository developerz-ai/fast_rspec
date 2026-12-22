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
        regexp, captures = compiled
        found = regexp.match(uri.to_s)
        return unless found

        mapping = variables.to_h { |name| [name, nil] }
        captures.zip(found.captures) do |(operator, list), text|
          next unless text

          values = values_from(OPERATORS.fetch(operator), parse_variables(list), text) or return nil
          mapping.merge!(values)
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

      # The regexp and the expression each of its groups captures, published together: threads
      # may match a template for the first time at once.
      def compiled
        @compiled ||= begin
          captures = []
          source = +''
          pattern.split(EXPRESSION, -1).each_slice(3) do |literal, operator, list|
            source << Regexp.escape(literal)
            next unless operator

            captures << [operator, list]
            source << expression_source(operator)
          end
          [Regexp.new("\\A#{source}\\z"), captures].freeze
        end
      end

      def expression_source(operator)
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

      # Nil when the template could not have produced the text: a name it does not have, or one
      # twice. The first exploded variable takes, as a Hash, every pair that no variable written
      # without `*` names; the other exploded ones get nothing.
      def named_values(syntax, variables, text)
        pairs = text.split(syntax.joiner, -1).map { |pair| pair.split('=', 2) }
        collector = variables.find { |_, modifier| modifier == '*' }&.first
        single = variables.filter_map { |name, modifier| name unless modifier == '*' }
        own, rest = pairs.partition { |name, _| single.include?(name) }
        return unless producible?(syntax, own, rest, collector)

        variables.to_h { |name, modifier| [name, named_value(name, modifier, own, rest, collector)] }
      end

      def named_value(name, modifier, own, rest, collector)
        return collected(rest) if name == collector
        return if modifier == '*'

        own.assoc(name)&.then { |_, value| Percent.decode(value.to_s) }
      end

      def producible?(syntax, own, rest, collector)
        names = own.map(&:first)
        names.uniq.size == names.size && (collector || rest.empty?) &&
          (syntax.lead == ';' || (own + rest).all? { |pair| pair.size == 2 })
      end

      def collected(pairs)
        pairs.to_h { |name, value| [Percent.decode(name), Percent.decode(value.to_s)] } unless pairs.empty?
      end

      def expand_expression(syntax, variables, values)
        parts = variables.filter_map do |name, modifier|
          value = values[name]
          expand_variable(syntax, name, modifier, value) unless value.nil? || value == [] || value == {}
        end
        parts.empty? ? '' : "#{syntax.lead}#{parts.join(syntax.joiner)}"
      end

      def expand_variable(syntax, name, modifier, value)
        return expand_pairs(syntax, name, modifier, value) if value.is_a?(Hash)

        list = Array(value).map { |element| encode(syntax, element, modifier) }
        if modifier == '*'
          list = list.map { |element| "#{name}=#{element}" } if syntax.named
          return list.join(syntax.joiner)
        end

        syntax.named ? "#{name}=#{list.join(',')}" : list.join(',')
      end

      # Exploded, each key is a name of its own; otherwise keys and values alternate in one list.
      def expand_pairs(syntax, name, modifier, hash)
        pairs = hash.map { |key, value| [encode(syntax, key, nil), encode(syntax, value, nil)] }
        return pairs.map { |pair| pair.join('=') }.join(syntax.joiner) if modifier == '*'

        list = pairs.flatten.join(',')
        syntax.named ? "#{name}=#{list}" : list
      end

      def encode(syntax, value, modifier)
        text = value.to_s
        text = text[0, modifier[1..].to_i] if modifier&.start_with?(':')
        Percent.encode(text, syntax.chars == RESERVED ? %r{[^a-zA-Z0-9\-._~:/?#\[\]@!$&'()*+,;=%]}n : Percent::UNSAFE)
      end
    end
  end
end
