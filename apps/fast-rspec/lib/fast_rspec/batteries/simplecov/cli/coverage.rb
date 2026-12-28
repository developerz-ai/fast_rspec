# frozen_string_literal: true

module SimpleCov
  module CLI
    # The percentages of one file.
    class Coverage < Command
      private

      def define_options(parser) = define_report_options(parser)

      def call(arguments)
        file = arguments.first or raise Failure, 'missing file argument'
        name, data = report.find(file)
        return print_json(name => data) if @json

        stdout.puts(name)
        entry = Entry.new(data)
        CRITERIA.each_key do |criterion|
          percent = entry.percent(criterion)
          statistics(criterion, percent, entry.covered(criterion), entry.total(criterion)) if percent
        end
        0
      end
    end
  end
end
