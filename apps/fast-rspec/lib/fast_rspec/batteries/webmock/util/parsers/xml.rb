# frozen_string_literal: true

require 'strscan'

module WebMock
  module Util
    module Parsers
      # XML to nested hashes: an element is `name => content`, attributes sit beside child
      # elements, repeated children become an array and Rails' `type` attributes cast values.
      class XML
        ENTITIES = { 'lt' => '<', 'gt' => '>', 'amp' => '&', 'quot' => '"', 'apos' => "'" }.freeze
        NAME = %r{[^\s=<>/!?"']+}
        MARKUP_TO_SKIP = /<!--.*?-->|<\?.*?\?>|<!DOCTYPE(?:[^\[>]|\[.*?\])*>/m

        # Casts are lambdas so the date and decimal libraries load only for documents using them.
        CASTS = {
          'integer' => lambda(&:to_i),
          'boolean' => ->(text) { text.strip != 'false' },
          'datetime' => ->(text) { XML.time(text) },
          'dateTime' => ->(text) { XML.time(text) },
          'date' => ->(text) { XML.date(text) },
          'decimal' => ->(text) { XML.decimal(text) },
          'double' => lambda(&:to_f),
          'float' => lambda(&:to_f),
          'string' => lambda(&:to_s),
          'base64Binary' => ->(text) { text.unpack1('m') }
        }.freeze

        Element = Struct.new(:name, :attributes, :children, :text)

        class << self
          def parse(xml) = new(xml).parse

          def time(text)
            require 'time'
            Time.parse(text).utc
          end

          def date(text)
            require 'date'
            Date.parse(text)
          end

          def decimal(text)
            require 'bigdecimal'
            BigDecimal(text)
          end
        end

        def initialize(xml)
          @xml = xml
          @scanner = StringScanner.new(xml)
        end

        def parse
          return {} if @xml.strip.empty?

          skip_prolog
          root = element
          skip_prolog
          invalid('content after the root element') unless @scanner.eos?
          { root.name => value_of(root) }
        end

        private

        def invalid(reason)
          raise ParseError, "Invalid XML string: #{@xml}, Error: #{reason} at #{@scanner.pos}"
        end

        def skip_prolog
          nil while @scanner.skip(/\s+/) || @scanner.skip(MARKUP_TO_SKIP)
        end

        def element
          @scanner.skip('<') || invalid('expected an element')
          tag = @scanner.scan(NAME) || invalid('expected an element name')
          node = Element.new(tag.tr('-', '_'), attributes, [], +'')
          return node if @scanner.skip(%r{\s*/>})

          @scanner.skip(/\s*>/) || invalid("malformed <#{tag}>")
          content(node) until @scanner.skip(%r{</#{Regexp.escape(tag)}\s*>})
          node
        end

        def attributes
          found = {}
          while @scanner.skip(/\s+(?=#{NAME})/o)
            name = @scanner.scan(NAME)
            @scanner.skip(/\s*=\s*/) || invalid("attribute #{name} has no value")
            quoted = @scanner.scan(/"[^"<]*"|'[^'<]*'/) || invalid("attribute #{name} is not quoted")
            found[name.tr('-', '_')] = unescape(quoted[1..-2])
          end
          found
        end

        def content(node)
          if @scanner.skip(MARKUP_TO_SKIP) then nil
          elsif @scanner.skip('<![CDATA[') then add_text(node, @scanner.scan_until(/\]\]>/)&.delete_suffix(']]>'))
          elsif @scanner.check(%r{<[^/]}) then node.children << element
          else add_text(node, @scanner.scan(/[^<]+/)&.then { |text| unescape(text) })
          end
        end

        # Whitespace between elements is layout.
        def add_text(node, text)
          node.text << (text || invalid("<#{node.name}> is not closed")) unless text&.strip&.empty?
        end

        def unescape(text)
          text.gsub(/&(?:#(\d+)|#x(\h+)|(\w+));/) do
            if ::Regexp.last_match(1) then [::Regexp.last_match(1).to_i].pack('U')
            elsif ::Regexp.last_match(2) then [::Regexp.last_match(2).hex].pack('U')
            else ENTITIES.fetch(::Regexp.last_match(3)) { ::Regexp.last_match(0) }
            end
          end
        end

        def value_of(node)
          type = node.attributes['type']
          attributes = node.attributes.except('nil')
          attributes.delete('type') if CASTS.key?(type)
          return cast(node.text, type) unless node.text.empty?

          children = grouped_children(node)
          return children.values.flatten if type == 'array'

          hash = children.transform_values { |values| values.one? ? values.first : values }.merge(attributes)
          hash unless hash.empty?
        end

        def grouped_children(node)
          node.children.group_by(&:name).transform_values { |same| same.map { |child| value_of(child) } }
        end

        def cast(text, type) = CASTS.key?(type) ? CASTS[type].call(text) : text
      end
    end
  end
end
