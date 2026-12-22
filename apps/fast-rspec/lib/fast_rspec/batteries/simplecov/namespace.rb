# frozen_string_literal: true

require 'fast_rspec/batteries/simplecov/internals'
require 'fast_rspec/batteries/simplecov/version'

# Upstream's constants, loaded on first use: a run that only collects coverage never loads
# the report code.
module SimpleCov
  base = 'fast_rspec/batteries/simplecov'

  autoload :AtomicFile,              "#{base}/atomic_file"
  autoload :Baseline,                "#{base}/baseline"
  autoload :Color,                   "#{base}/color"
  autoload :CommandGuesser,          "#{base}/command_guesser"
  autoload :Combine,                 "#{base}/combine"
  autoload :Configuration,           "#{base}/configuration"
  autoload :ConfigurationError,      "#{base}/configuration_error"
  autoload :CoverageStatistics,      "#{base}/coverage_statistics"
  autoload :CoverageViolations,      "#{base}/coverage_violations"
  autoload :Deprecation,             "#{base}/deprecation"
  autoload :Directive,               "#{base}/directive"
  autoload :ExitCodes,               "#{base}/exit_codes"
  autoload :FileList,                "#{base}/file_list"
  autoload :GroupNames,              "#{base}/group_names"
  autoload :History,                 "#{base}/history"
  autoload :LastRun,                 "#{base}/last_run"
  autoload :Lifecycle,               "#{base}/lifecycle"
  autoload :LinesClassifier,         "#{base}/lines_classifier"
  autoload :ParallelAdapters,        "#{base}/parallel_adapters"
  autoload :ParallelCoordination,    "#{base}/parallel_coordination"
  autoload :Profiles,                "#{base}/profiles"
  autoload :Reporting,               "#{base}/reporting"
  autoload :Result,                  "#{base}/result"
  autoload :ResultAdapter,           "#{base}/result_adapter"
  autoload :ResultMerger,            "#{base}/result_merger"
  autoload :RunIdentity,             "#{base}/run_identity"
  autoload :SimulateCoverage,        "#{base}/simulate_coverage"
  autoload :SourceFile,              "#{base}/source_file"
  autoload :StaticCoverageExtractor, "#{base}/static_coverage_extractor"
  autoload :UnloadedFiles,           "#{base}/unloaded_files"
  autoload :UselessResultsRemover,   "#{base}/useless_results_remover"
  autoload :ViewCoverage,            "#{base}/view_coverage"

  %i[Filter StringFilter LegacyStringFilter RegexFilter BlockFilter GlobFilter ArrayFilter].each do |name|
    autoload name, "#{base}/filter"
  end

  module Formatter
    base = 'fast_rspec/batteries/simplecov/formatter'

    autoload :Base,              "#{base}/base"
    autoload :BaselineFormatter, "#{base}/baseline_formatter"
    autoload :HTMLFormatter,     "#{base}/html_formatter"
    autoload :JSONFormatter,     "#{base}/json_formatter"
    autoload :MultiFormatter,    "#{base}/multi_formatter"
    autoload :SimpleFormatter,   "#{base}/simple_formatter"
  end
end
