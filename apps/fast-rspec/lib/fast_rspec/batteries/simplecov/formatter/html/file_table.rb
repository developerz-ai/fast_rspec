# frozen_string_literal: true

module SimpleCov
  module Formatter
    class HTMLFormatter
      # One tab: totals and a sortable row per file.
      class FileTable
        include Markup

        CELLS = {
          line: 't-file__coverage', branch: 't-file__branch-coverage', method: 't-file__method-coverage'
        }.freeze

        def initialize(name, id, files)
          @name = name
          @id = id
          @files = files
        end

        def to_s
          <<~HTML
            <section class="file_list_container" id="#{@id}" role="tabpanel">
            <h2><span class="group_name">#{h(@name)}</span> <span class="covered_percent">#{percent(primary_percent(@files))}</span></h2>
            <p><b>#{@files.size}</b> files in total.#{" #{@files.covered_strength.round(2)} hits per line." if lines?}</p>
            #{measured_criteria.map { |criterion| summary(criterion, @files.coverage_statistics.fetch(criterion)) }.join("\n")}
            <table class="file_list">
            <thead><tr>#{headings}</tr></thead>
            <tbody>
            #{@files.map { |file| row(file) }.join("\n")}
            </tbody>
            </table>
            </section>
          HTML
        end

        private

        def headings
          names = ['File']
          names.push('% covered', 'Lines', 'Relevant', 'Covered', 'Missed', 'Hits / line') if lines?
          (measured_criteria - [:line]).each do |criterion|
            plural = PLURALS.fetch(criterion.to_s).capitalize
            names.push("#{criterion.capitalize} coverage", plural, "#{plural} missed")
          end
          names.map { |name| "<th><button type=\"button\">#{name}</button></th>" }.join
        end

        def lines? = measured_criteria.include?(:line)

        def row(file)
          name = h(short_name(file))
          cells = measured_criteria.flat_map { |criterion| cells(file, criterion) }
          "<tr class=\"t-file\"><td class=\"t-file__name\"><a href=\"##{file_id(file)}\" class=\"src_link\" " \
            "title=\"#{name}\">#{name}</a></td>#{cells.join}</tr>"
        end

        def cells(file, criterion)
          stats = file.coverage_statistics.fetch(criterion)
          return [coverage_cell(criterion, stats), *numbers(stats.total, stats.missed)] unless criterion == :line

          strength = Kernel.format('%.2f', stats.strength)
          [coverage_cell(:line, stats), *numbers(file.src.size, stats.total, stats.covered, stats.missed, strength)]
        end

        def coverage_cell(criterion, stats)
          percent = Kernel.format('%.2f', stats.percent.floor(2))
          "<td class=\"#{CELLS.fetch(criterion)} #{grade(stats.percent)}\">#{percent} %</td>"
        end

        def numbers(*values) = values.map { |value| "<td>#{value}</td>" }
      end
    end
  end
end
