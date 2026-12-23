# frozen_string_literal: true

require 'coverage'
require 'fast_rspec/batteries/simplecov/namespace'

module SimpleCov
  # Coverage data for a tracked file that nothing loaded: all of it missed.
  module SimulateCoverage
    module_function

    # +synthesize+: whether to find its branches and methods, which takes compiling it.
    def call(absolute_path, synthesize: true, lines: true)
      source = File.file?(absolute_path) ? SourceFile::Reader.read(absolute_path) : []
      tables = synthesize ? StaticCoverageExtractor.call(source.join) : StaticCoverageExtractor::EMPTY
      lines ? { 'lines' => lines_of(absolute_path, source), **tables } : tables
    end

    # What Ruby would measure, less what comments leave out.
    def lines_of(path, source)
      relevant = LinesClassifier.new.classify(source)
      return relevant if source.empty? || !Coverage.respond_to?(:line_stub)

      Coverage.line_stub(path).zip(relevant).map { |hits, code| hits if code }
    rescue SyntaxError
      relevant
    end
  end
end
