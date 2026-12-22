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

        def percent(value) = "<span class=\"#{grade(value)}\">#{value.round(2)}%</span>"

        def grade(value)
          return 'green' if value > 90

          value > 80 ? 'yellow' : 'red'
        end

        def summary(criterion, stats)
          name = PLURALS.fetch(criterion.to_s)
          kind = criterion == :line ? 'relevant' : 'total'
          "<p class=\"t-#{criterion}-summary\"><b>#{stats.total}</b> #{kind} #{name}, " \
            "<span class=\"green\"><b>#{stats.covered}</b> #{name} covered</span> and " \
            "<span class=\"red\"><b>#{stats.missed}</b> #{name} missed.</span> (#{percent(stats.percent)})</p>"
        end

        def measured_criteria
          @measured_criteria ||= [
            :line, (:branch if ::SimpleCov.branch_coverage?), (:method if ::SimpleCov.method_coverage?)
          ].compact
        end

        def file_id(file) = Digest::SHA1.hexdigest(file.filename)

        def short_name(file) = file.project_filename.delete_prefix('/')
      end
    end
  end
end
