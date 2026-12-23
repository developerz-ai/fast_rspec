# frozen_string_literal: true

require 'cgi/escape'
require 'digest'

module SimpleCov
  module Formatter
    class HTMLFormatter
      # What the parts of the page share. Class names such as `t-file`, `src_link` and
      # `file_list_container` are those of simplecov-html: scripts and tests address them.
      module Markup
        PLURALS = { 'line' => 'lines', 'branch' => 'branches', 'method' => 'methods' }.freeze

        private

        # Source that is not valid UTF-8 shows replacement characters instead of breaking the page.
        def h(text) = CGI.escapeHTML(text.to_s.scrub)

        def percent(value) = "<span class=\"#{grade(value)}\">#{value.floor(2)}%</span>"

        def grade(value) = Color.for_percent(value).to_s

        def summary(criterion, stats)
          name = PLURALS.fetch(criterion.to_s)
          kind = criterion == :line ? 'relevant' : 'total'
          "<p class=\"t-#{criterion}-summary\"><b>#{stats.total}</b> #{kind} #{name}, " \
            "<span class=\"green\"><b>#{stats.covered}</b> #{name} covered</span> and " \
            "<span class=\"red\"><b>#{stats.missed}</b> #{name} missed.</span> (#{percent(stats.percent)})</p>"
        end

        def measured_criteria
          @measured_criteria ||= %i[line branch method].select { |name| ::SimpleCov.public_send(:"#{name}_coverage?") }
        end

        # Of the criterion that speaks for all of them.
        def primary_percent(files)
          files.covered_percent(::SimpleCov.coverage_statistics_key(::SimpleCov.primary_coverage)) || 100.0
        end

        def file_id(file) = Digest::SHA1.hexdigest(file.filename)

        def short_name(file) = file.project_filename
      end
    end
  end
end
