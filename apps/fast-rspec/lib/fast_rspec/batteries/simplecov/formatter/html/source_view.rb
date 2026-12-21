# frozen_string_literal: true

module SimpleCov
  module Formatter
    class HTMLFormatter
      # One file's source, a list item per line.
      class SourceView
        include Markup

        def initialize(file)
          @file = file
          @branches = measured_criteria.include?(:branch) ? file.branches_report : {}
        end

        # Written once per file: a write per line costs more than building the line.
        def to_s
          html = "<article class=\"source_table\" id=\"#{file_id(@file)}\" hidden>\n"
          html << "<div class=\"header\"><h3>#{h(short_name(@file))}</h3>\n"
          measured_criteria.each { |criterion| html << summary(criterion, @file.coverage_statistics.fetch(criterion)) }
          html << missed_methods << "</div>\n<pre><ol>"
          add_lines(html)
          html << "</ol></pre>\n</article>\n"
        end

        private

        def missed_methods
          return '' unless measured_criteria.include?(:method) && @file.missed_methods.any?

          "<p>Never called: #{@file.missed_methods.map { |method| "<code>#{h(method)}</code>" }.join(', ')}</p>"
        end

        # No whitespace between tags: inside <pre> it would show. The list numbers the lines.
        def add_lines(html)
          hits = @file.line_hits
          h(@file.src.join).each_line(chomp: true).with_index do |text, index|
            count = hits[index]
            arms = @branches[index + 1]
            html << '<li class="' << status(count, arms) << '">'
            add_badges(html, count, arms)
            html << '<code class="ruby">' << text << '</code></li>'
          end
        end

        def add_badges(html, count, arms)
          html << '<span class="hits">' << count.to_s << '</span>' unless count.nil? || count.eql?(0)
          arms&.each { |type, hits| html << branch(type, hits) }
        end

        def status(hits, arms)
          return 'missed-branch' if arms&.any? { |_type, count| count.zero? }
          return 'never' if hits.nil?
          return 'skipped' if hits == SourceFile::SKIPPED

          hits.zero? ? 'missed' : 'covered'
        end

        def branch(type, count)
          "<span class=\"hits\" title=\"#{type} branch hit #{count} times\">#{type}: #{count}</span>"
        end
      end
    end
  end
end
