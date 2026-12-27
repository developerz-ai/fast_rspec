# frozen_string_literal: true

require 'coverage'
require 'fast_rspec/batteries/simplecov/namespace'

module SimpleCov
  # Coverage data for a tracked file that nothing loaded: all of it missed.
  module SimulateCoverage
    module_function

    # +synthesize+: whether to find its branches and methods, which takes compiling it. +stub+: what Ruby says about
    # its lines, if that is known.
    def call(absolute_path, synthesize: true, lines: true, stub: nil)
      source = File.file?(absolute_path) ? SourceFile::Reader.read(absolute_path) : []
      tables = synthesize ? StaticCoverageExtractor.call(source.join) : StaticCoverageExtractor::EMPTY
      lines ? { 'lines' => lines_of(absolute_path, source, stub), **tables } : tables
    end

    # What Ruby would measure, less what comments leave out.
    def lines_of(path, source, stub = nil)
      relevant = LinesClassifier.new.classify(source)
      stub ||= Coverage.line_stub(path) if Coverage.respond_to?(:line_stub) && source.any?
      stub ? stub.zip(relevant).map { |hits, code| hits if code } : relevant
    rescue SyntaxError
      relevant
    end
  end
end
