# frozen_string_literal: true

module RSpec
  module Core
    # Quoting for the commands we print for people to paste into their shell.
    module ShellEscape
      SHELLS_ALLOWING_UNQUOTED_IDS = %w[bash ksh fish].freeze

      module_function

      def quote(argument)
        "'#{argument.to_s.gsub("'", "\\\\'")}'"
      end

      def escape(shell_command)
        return quote(shell_command) if RSpec::Support::OS.windows? # where a backslash separates directories

        # A backslash in front of a newline would remove it instead.
        shell_command.to_s.gsub(%r{[^A-Za-z0-9_\-.,:/@\n]}) { |char| "\\#{char}" }.gsub("\n", "'\n'")
      end

      # zsh and others would read `spec.rb[1:2]` as a glob.
      def conditionally_quote(id)
        shell_allows_unquoted_ids? ? id : quote(id)
      end

      def shell_allows_unquoted_ids?
        SHELLS_ALLOWING_UNQUOTED_IDS.include?(ENV['SHELL'].to_s.split('/').last)
      end
    end
  end
end
