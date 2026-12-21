# frozen_string_literal: true

module RSpec
  module Core
    module Formatters
      # Highlights code snippets with CodeRay, if it is installed and colors are on.
      class SyntaxHighlighter
        RSPEC_KEYWORDS = %w[describe context it specify before after around let subject expect allow].freeze

        def self.attempt_to_add_rspec_terms_to_coderay_keywords
          CodeRay::Scanners::Ruby::Patterns::IDENT_KIND.add(RSPEC_KEYWORDS, :keyword)
        rescue Exception # rubocop:disable Lint/RescueException, Lint/SuppressedException -- CodeRay's internals may change
        end

        def initialize(configuration)
          @configuration = configuration
        end

        def highlight(lines)
          implementation.highlight_syntax(lines)
        end

        # @private
        module CodeRayImplementation
          RESET_CODE = "\e[0m"

          def self.highlight_syntax(lines)
            highlighted = CodeRay.encode(lines.join("\n"), :ruby, :terminal)
            # Ends the color of the failure message, which is still on, in front of the code.
            highlighted.split("\n").map { |line| line.sub(/\S/) { |char| RESET_CODE + char } }
          rescue Support::AllExceptionsExceptOnesWeMustNotRescue
            lines
          end
        end

        # @private
        module NoSyntaxHighlightingImplementation
          def self.highlight_syntax(lines) = lines
        end

        WindowsImplementation = NoSyntaxHighlightingImplementation

        private

        def implementation
          return WindowsImplementation if RSpec::Support::OS.windows?
          return NoSyntaxHighlightingImplementation unless @configuration.color_enabled?

          color_enabled_implementation
        end

        def color_enabled_implementation
          @color_enabled_implementation ||= begin
            require 'coderay'
            self.class.attempt_to_add_rspec_terms_to_coderay_keywords
            CodeRayImplementation
          rescue LoadError
            NoSyntaxHighlightingImplementation
          end
        end
      end
    end
  end
end
