# frozen_string_literal: true

module SimpleCov
  module Formatter
    class JSONFormatter
      # A result in the format of simplecov's published schema, whose URL the document names.
      class Document
        SCHEMA_VERSION = '1.3'
        SCHEMA = 'https://raw.githubusercontent.com/simplecov-ruby/simplecov/main/schemas/' \
                 "coverage-v#{SCHEMA_VERSION}.schema.json".freeze
        private_constant :SCHEMA_VERSION, :SCHEMA

        def initialize(result, include_source:)
          @result = result
          @include_source = include_source
          @criteria = %i[line branch method].select { |name| ::SimpleCov.public_send(:"#{name}_coverage?") }
        end

        def to_h
          document = {
            '$schema': SCHEMA,
            meta: meta,
            total: statistics(@result),
            coverage: @result.files.to_h { |file| [file.project_filename, file(file)] },
            groups: @result.groups.transform_values { |files| group(files) },
            errors: Errors.new(@result).to_h
          }
          history = History.entries_with(@result)
          document[:history] = history if history.size > 1
          document
        end

        private

        def meta
          _branch, commit = History.git_info
          {
            schema_version: SCHEMA_VERSION, simplecov_version: VERSION,
            command_name: @result.command_name, command_names: @result.command_names,
            project_name: ::SimpleCov.project_name, timestamp: @result.created_at.iso8601(3),
            root: ::SimpleCov.root, commit: commit, primary_coverage: ::SimpleCov.primary_coverage.to_s,
            **%i[line branch method].to_h { |criterion| [:"#{criterion}_coverage", @criteria.include?(criterion)] }
          }
        end

        def group(files) = { **statistics(files), files: files.map(&:project_filename) }

        def statistics(source)
          statistics = source.coverage_statistics
          tables = {}
          tables[:lines] = { **numbers(statistics[:line]), omitted: statistics[:line].omitted } if statistics[:line]
          tables[:branches] = numbers(statistics[:branch]) if statistics[:branch]
          tables[:methods] = numbers(statistics[:method]) if statistics[:method]
          tables
        end

        def numbers(stats)
          { covered: stats.covered, missed: stats.missed, total: stats.total, percent: stats.percent,
            strength: stats.strength }
        end

        def file(file)
          formatted = @include_source ? { source: file.src.map(&:chomp) } : {}
          formatted.merge!(lines(file)) if @criteria.include?(:line)
          formatted.merge!(branches(file)) if @criteria.include?(:branch)
          formatted.merge!(methods_of(file)) if @criteria.include?(:method)
          formatted
        end

        def lines(file)
          hits = file.line_hits.map { |count| count == SourceFile::SKIPPED ? 'ignored' : count }
          { lines: hits, **totals(file, :line, 'lines'), omitted_lines: file.coverage_statistics(:line).omitted }
        end

        def branches(file)
          branches = file.branches.map do |branch|
            { type: branch.type, start_line: branch.start_line, end_line: branch.end_line, coverage: hits(branch),
              inline: branch.inline?, report_line: branch.report_line }
          end
          { branches: branches, **totals(file, :branch, 'branches') }
        end

        def methods_of(file)
          methods = file.methods.map do |method|
            { name: method.to_s, start_line: method.start_line, end_line: method.end_line, coverage: hits(method) }
          end
          { methods: methods, **totals(file, :method, 'methods') }
        end

        def totals(file, criterion, name)
          stats = file.coverage_statistics(criterion)
          { "#{name}_covered_percent": stats.percent, "covered_#{name}": stats.covered,
            "missed_#{name}": stats.missed, "total_#{name}": stats.total }
        end

        def hits(region) = region.skipped? ? 'ignored' : region.coverage
      end
    end
  end
end
