# frozen_string_literal: true

module SimpleCov
  module CLI
    # The totals, of everything and of each group.
    class Report < Command
      TOTAL = 'All Files'

      private

      def define_options(parser) = define_report_options(parser)

      def call(_arguments)
        total = section('total') { |value| value.is_a?(Hash) || '"total" must be an object' }
        groups = section('groups') { |value| groups?(value) || '"groups" must be an object of objects' }
        total = measured(total)
        groups = groups.transform_values { |group| measured(group) }
        return print_json(total: total, groups: groups) if @json

        print_section(TOTAL, total)
        groups.each { |name, group| print_section(name == TOTAL ? "#{TOTAL} (group)" : name, group) }
        0
      end

      # The block says what is wrong with it, or true.
      def section(name)
        value = report.document.fetch(name, {})
        problem = yield value
        problem == true ? value : report.invalid(problem)
      end

      def groups?(value) = value.is_a?(Hash) && value.values.all?(Hash)

      # Of each criterion that has something to cover.
      def measured(statistics)
        CRITERIA.each_value.with_object({}) do |name, kept|
          numbers = statistics[name]
          next unless numbers.is_a?(Hash) && numbers['total'].to_i.positive?

          kept[name] = %w[percent covered total].to_h { |key| [key, numbers[key]] }
        end
      end

      def print_section(name, statistics)
        stdout.puts(name)
        CRITERIA.each do |criterion, key|
          statistics(criterion, *statistics[key].values) if statistics.key?(key)
        end
        stdout.puts
      end
    end
  end
end
