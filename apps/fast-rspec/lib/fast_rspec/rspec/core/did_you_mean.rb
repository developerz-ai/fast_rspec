# frozen_string_literal: true

module RSpec
  module Core
    # Suggests spec files whose name is close to one that could not be loaded.
    class DidYouMean
      MAX_SUGGESTIONS = 3
      INDENT = ' ' * 20

      attr_reader :relative_file_name

      def initialize(relative_file_name)
        @relative_file_name = relative_file_name
      end

      def call
        return hint unless defined?(::DidYouMean::SpellChecker)

        found = suggestions
        return '' if found.empty?

        commands = found.map { |file| "\n#{INDENT}rspec ./#{file}" }.join
        Formatters::ConsoleCodes.wrap(" - Did you mean?#{commands}\n", :failure)
      end

      private

      def suggestions
        checker = ::DidYouMean::SpellChecker.new(dictionary: Dir['spec/**/*.rb'])
        checker.correct(relative_file_name.sub('./', '')).first(MAX_SUGGESTIONS)
      end

      def hint
        "\nHint: Install the `did_you_mean` gem in order to provide suggestions for similarly named files."
      end
    end
  end
end
