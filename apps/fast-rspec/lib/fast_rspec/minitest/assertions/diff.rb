# frozen_string_literal: true

module Minitest
  # Rendering of values and of the difference between them.
  module Assertions
    DIFF_COMMANDS = ['gdiff -u', 'diff -u'].freeze
    LONG_VALUE = 30

    # A `\n` in inspect output: written by inspect for a newline, or literally in the value
    # (and then escaped once more).
    NEWLINE = /(?<!\\|^)\\n/
    ESCAPED_NEWLINE = /(?<=\\|^)\\n/

    class << self
      attr_writer :diff

      # The external diff command, or nil when there is none.
      def diff
        return @diff if defined?(@diff)

        commands = Gem.win_platform? ? ['diff.exe -u'] : DIFF_COMMANDS
        @diff = commands.find { |command| system(command.split.first, __FILE__, __FILE__, out: File::NULL) }
      end
    end

    def diff(exp, act)
      expected, actual = things_to_diff(exp, act)
      return "Expected: #{mu_pp(exp)}\n  Actual: #{mu_pp(act)}" unless expected

      result = __run_diff(expected, actual)
      return result unless result.empty?

      "No visible difference in the #{exp.class}#inspect output.\n" \
        "You should look at the implementation of #== on #{exp.class} or its members.\n" \
        "#{expected}"
    end

    # The two texts to compare, or false when they are clearer side by side.
    def things_to_diff(exp, act)
      texts = [exp, act].map { |value| mu_pp_for_diff(value) }
      worth_it = texts.first == texts.last ||
                 texts.any? { |text| text.size > LONG_VALUE || (text.include?("\n") ^ text.include?('\n')) }
      worth_it && Assertions.diff && texts
    end

    # inspect, plus the encoding of strings that are not plain text here.
    def mu_pp(obj)
      text = obj.inspect.encode(Encoding.default_external)
      return text unless obj.is_a?(String) && !(obj.encoding == Encoding.default_external && obj.valid_encoding?)

      "# encoding: #{obj.encoding}\n#    valid: #{obj.valid_encoding?}\n#{text}"
    end

    # mu_pp with real line breaks, to diff by line, and without addresses, which always differ.
    # A value with both kinds of `\n` stays as it is: breaking either would be ambiguous.
    def mu_pp_for_diff(obj)
      text = mu_pp(obj)
      newline = text.match?(NEWLINE)
      escaped = text.match?(ESCAPED_NEWLINE)
      if newline && !escaped
        text = text.gsub('\n', "\n")
      elsif escaped && !newline
        text = text.gsub('\\\\n', "\\n\n")
      end
      text.gsub(/:0x[a-fA-F0-9]{4,}/, ':0xXXXXXX')
    end

    private

    def __run_diff(expected, actual)
      Tempfile.create('expect') do |a|
        a.puts expected
        a.flush
        Tempfile.create('butwas') do |b|
          b.puts actual
          b.flush
          `#{Assertions.diff} #{a.path} #{b.path}`
            .sub(/^--- .+/, '--- expected').sub(/^\+\+\+ .+/, '+++ actual')
        end
      end
    end
  end
end
