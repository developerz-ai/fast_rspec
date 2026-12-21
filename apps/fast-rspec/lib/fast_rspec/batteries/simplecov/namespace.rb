# frozen_string_literal: true

require 'fast_rspec/batteries/simplecov/internals'
require 'fast_rspec/batteries/simplecov/version'

# Upstream's constants, loaded on first use: a run that only collects coverage never loads
# the report code.
module SimpleCov
  base = 'fast_rspec/batteries/simplecov'

  autoload :CommandGuesser,        "#{base}/command_guesser"
  autoload :Combine,               "#{base}/combine"
  autoload :Configuration,         "#{base}/configuration"
  autoload :CoverageStatistics,    "#{base}/coverage_statistics"
  autoload :ExitCodes,             "#{base}/exit_codes"
  autoload :FileList,              "#{base}/file_list"
  autoload :LastRun,               "#{base}/last_run"
  autoload :Lifecycle,             "#{base}/lifecycle"
  autoload :LinesClassifier,       "#{base}/lines_classifier"
  autoload :Profiles,              "#{base}/profiles"
  autoload :Reporting,             "#{base}/reporting"
  autoload :Result,                "#{base}/result"
  autoload :ResultAdapter,         "#{base}/result_adapter"
  autoload :ResultMerger,          "#{base}/result_merger"
  autoload :SimulateCoverage,      "#{base}/simulate_coverage"
  autoload :SourceFile,            "#{base}/source_file"
  autoload :UselessResultsRemover, "#{base}/useless_results_remover"

  %i[Filter StringFilter RegexFilter BlockFilter ArrayFilter].each { |name| autoload name, "#{base}/filter" }

  module Formatter
    base = 'fast_rspec/batteries/simplecov/formatter'

    autoload :HTMLFormatter,   "#{base}/html_formatter"
    autoload :JSONFormatter,   "#{base}/json_formatter"
    autoload :MultiFormatter,  "#{base}/multi_formatter"
    autoload :SimpleFormatter, "#{base}/simple_formatter"
  end
end
