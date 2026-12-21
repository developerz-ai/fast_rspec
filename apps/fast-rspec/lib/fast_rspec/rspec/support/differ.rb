# frozen_string_literal: true

require 'fast_rspec/rspec/support/encoded_string'
require 'fast_rspec/rspec/support/object_formatter'
require 'fast_rspec/rspec/support/hunk_generator'

module RSpec
  module Support
    # The diff under a failure message. Empty when one would not help: single-line strings,
    # numbers, procs, or a missing side.
    class Differ
      COLORS = { '+' => 32, '-' => 31, '@' => 34 }.freeze
      private_constant :COLORS

      def initialize(opts = {})
        @color = opts.fetch(:color, false)
        @object_preparer = opts.fetch(:object_preparer) { :itself.to_proc }
      end

      def color? = @color

      def diff(actual, expected)
        return '' if actual.nil? || expected.nil?

        items = flatten([actual, expected])
        if items.all?(String)
          return '' unless items.any? { |text| multiline?(text) }

          diff_as_string(coerce_to_string(actual), coerce_to_string(expected)).to_s
        elsif items.any? { |item| Proc === item || Numeric === item }
          ''
        else
          diff_as_object(actual, expected).to_s
        end
      end

      def diff_as_string(actual, expected)
        encoding = EncodedString.pick_encoding(actual, expected)
        actual = EncodedString.new(actual, encoding)
        expected = EncodedString.new(expected, encoding)
        colorize(render(HunkGenerator.new(actual, expected).hunks, encoding))
      rescue Encoding::CompatibilityError
        encoding_error(actual, expected)
      end

      def diff_as_object(actual, expected)
        diff_as_string(object_to_string(actual), object_to_string(expected))
      end

      private

      # A hunk that runs into the next one is merged into it and leaves only its newline
      # behind, as upstream's output has it.
      def render(hunks, encoding)
        output = EncodedString.new(+"\n", encoding)
        hunks.each_with_index do |hunk, index|
          following = hunks[index + 1]
          if following&.overlaps?(hunk)
            following.merge(hunk)
          else
            output << hunk.to_s
          end
          output << "\n"
        end
        output
      end

      # Array#flatten raises on recursion and trusts `to_ary`; one level at a time does neither.
      def flatten(items)
        loop do
          flat = items.flatten(1)
          return items if items == flat # this way round, elements only meet their like

          items = flat
        end
      end

      def multiline?(text) = text.include?("\n".encode(text.encoding))

      def coerce_to_string(value)
        return value unless Array === value

        value.map { |entry| Array === entry ? entry.inspect : entry.to_s.gsub("\n", '\n').gsub("\r", '\r') }
             .join("\n")
      end

      def object_to_string(object)
        object = @object_preparer.call(object)
        case object
        when Hash then hash_to_string(object)
        when Array then pretty(ObjectFormatter.prepare_for_inspection(object))
        when String then object.include?("\n") ? object : object.inspect
        else pretty(object)
        end
      end

      def pretty(object)
        require 'pp'
        PP.pp(object, +'')
      end

      # One entry per line, so that a changed value is a changed line.
      def hash_to_string(hash)
        require 'pp'
        entries = ObjectFormatter.prepare_for_inspection(hash).sort_by { |key, _| key.to_s }
        entries.map { |pair| "#{pair.map { |item| PP.singleline_pp(item, +'') }.join(' => ')}," }.join("\n")
      end

      def colorize(diff)
        return diff unless color?

        diff.lines.map { |line| "\e[#{color_code(line)}m#{line}\e[0m" }.join
      end

      def color_code(line)
        return 0 if line.start_with?('@') && !line.start_with?('@@')

        COLORS.fetch(line[0], 0)
      end

      def encoding_error(actual, expected)
        if actual.source_encoding == expected.source_encoding
          'Could not produce a diff because of the encoding of the string ' \
            "(#{expected.source_encoding})"
        else
          'Could not produce a diff because the encoding of the actual string ' \
            "(#{actual.source_encoding}) differs from the encoding of the expected " \
            "string (#{expected.source_encoding})"
        end
      end
    end
  end
end
