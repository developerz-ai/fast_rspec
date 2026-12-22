# frozen_string_literal: true

require 'fast_rspec/batteries/simplecov/namespace'

module SimpleCov
  # Coverage data for a tracked file that nothing loaded: every code line missed.
  module SimulateCoverage
    module_function

    def call(absolute_path)
      { 'lines' => LinesClassifier.new.classify(File.foreach(absolute_path)), 'branches' => {} }
    end
  end
end
