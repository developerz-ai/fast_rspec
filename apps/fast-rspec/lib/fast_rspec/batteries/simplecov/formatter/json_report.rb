# frozen_string_literal: true

require 'json'
require 'fast_rspec/batteries/simplecov/namespace'

# simplecov_json_formatter's constants; we stand in for that gem as well.
module SimpleCovJSONFormatter
  VERSION = '0.1.4'

  # A result as the Hash that becomes coverage.json.
  class ResultHashFormatter
    def initialize(result)
      @result = result
    end

    def format
      {
        meta: { simplecov_version: ::SimpleCov::VERSION },
        coverage: @result.files.to_h { |file| [file.filename, SourceFileFormatter.new(file).format] },
        groups: @result.groups.transform_values { |files| { lines: { covered_percent: files.covered_percent } } }
      }
    end
  end

  class SourceFileFormatter
    def initialize(source_file)
      @source_file = source_file
    end

    def format
      formatted = { lines: @source_file.lines.map { |line| hits(line) } }
      formatted[:branches] = @source_file.branches.map { |branch| branch_hash(branch) } if ::SimpleCov.branch_coverage?
      formatted[:methods] = @source_file.methods.map { |method| method_hash(method) } if ::SimpleCov.method_coverage?
      formatted
    end

    private

    def hits(part) = part.skipped? ? 'ignored' : part.coverage

    def branch_hash(branch)
      { type: branch.type, start_line: branch.start_line, end_line: branch.end_line, coverage: hits(branch) }
    end

    def method_hash(method)
      { name: method.to_s, start_line: method.start_line, end_line: method.end_line, coverage: hits(method) }
    end
  end

  class ResultExporter
    FILENAME = 'coverage.json'

    def initialize(result_hash)
      @result = result_hash
    end

    def export
      File.write(File.join(::SimpleCov.coverage_path, FILENAME), JSON.pretty_generate(@result))
    end
  end
end
