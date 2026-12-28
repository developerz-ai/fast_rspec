# frozen_string_literal: true

require 'rbconfig'

module SimpleCov
  module CLI
    # Shows the page with the report in a browser.
    class Open < Command
      OPENERS = { /darwin/ => %w[open], /mswin|mingw|cygwin/ => ['cmd', '/c', 'start', ''],
                  /linux|bsd|solaris/ => %w[xdg-open] }.freeze
      private_constant :OPENERS

      private

      def define_options(parser)
        parser.on('--report PATH') { |path| @page = path }
      end

      def call(_arguments)
        page = @page || settings.page
        raise Failure, "#{page} not found" unless File.exist?(page)

        system = RbConfig::CONFIG['host_os']
        _pattern, opener = OPENERS.find { |pattern, _opener| pattern.match?(system) }
        raise Failure, "no known opener for #{system}" unless opener

        Kernel.system(*opener, page) ? 0 : 1
      end
    end
  end
end
