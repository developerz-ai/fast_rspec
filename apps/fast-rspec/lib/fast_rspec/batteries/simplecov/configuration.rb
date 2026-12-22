# frozen_string_literal: true

require 'fast_rspec/batteries/simplecov/namespace'

module SimpleCov
  # The settings DSL. SimpleCov itself extends it; a plain object may include it.
  module Configuration
    autoload :Criteria,   'fast_rspec/batteries/simplecov/configuration/criteria'
    autoload :Thresholds, 'fast_rspec/batteries/simplecov/configuration/thresholds'

    include Criteria
    include Thresholds

    attr_writer :filters, :groups, :formatter, :print_error_status

    # Every setting that takes an optional value reads without one and writes with one.
    def root(root = nil)
      return @root if defined?(@root) && root.nil?

      @coverage_path = nil
      @root = File.expand_path(root || Dir.getwd)
    end

    def coverage_dir(dir = nil)
      return @coverage_dir if defined?(@coverage_dir) && dir.nil?

      @coverage_path = nil
      @coverage_dir = dir || 'coverage'
    end

    # Absolute, and created on first use.
    def coverage_path
      @coverage_path ||= File.expand_path(coverage_dir, root).tap do |path|
        require 'fileutils'
        FileUtils.mkdir_p(path)
      end
    end

    # Files matching the glob are reported even when nothing loads them; nil turns it off.
    def track_files(glob)
      @tracked_files = glob
    end

    def tracked_files
      @tracked_files if defined?(@tracked_files)
    end

    def filters = @filters ||= []

    def groups = @groups ||= {}

    def add_filter(filter_argument = nil, &filter_proc)
      filters << parse_filter(filter_argument, filter_proc)
    end

    def add_group(group_name, filter_argument = nil, &filter_proc)
      groups[group_name] = parse_filter(filter_argument, filter_proc)
    end

    # Keys this suite's entry in .resultset.json.
    def command_name(name = nil)
      @command_name = name unless name.nil?
      @command_name ||= CommandGuesser.guess
    end

    def project_name(new_name = nil)
      @project_name = new_name if new_name.is_a?(String)
      @project_name ||= File.basename(root).capitalize.tr('_', ' ')
    end

    def formatter(formatter = nil)
      return @formatter if defined?(@formatter) && formatter.nil?

      @formatter = formatter ||
                   raise('No formatter configured. Please specify a formatter using ' \
                         'SimpleCov.formatter = SimpleCov::Formatter::SimpleFormatter')
    end

    def formatters=(formatters)
      @formatter = Formatter::MultiFormatter.new(formatters)
    end

    def formatters = Array(formatter)

    def print_error_status
      defined?(@print_error_status) ? @print_error_status : true
    end

    def nocov_token(token = nil)
      return @nocov_token if defined?(@nocov_token) && token.nil?

      @nocov_token = token || 'nocov'
    end
    alias skip_token nocov_token

    def profiles = @profiles ||= Profiles.new

    def adapters
      warn "#{caller(1..1).first}: [DEPRECATION] #adapters is deprecated. Use #profiles instead."
      profiles
    end

    def configure(&)
      FastRspec::Batteries::SimpleCov::Dsl.evaluate(self, &)
    end

    # Without a block: what to run at exit, which is nothing when coverage never started.
    def at_exit(&block)
      return proc {} unless running || block

      @at_exit = block if block
      @at_exit ||= proc { ::SimpleCov.result.format! }
    end

    def enable_for_subprocesses(value = nil)
      return @enable_for_subprocesses if defined?(@enable_for_subprocesses) && value.nil?

      @enable_for_subprocesses = value || false
    end

    def enabled_for_subprocesses? = enable_for_subprocesses

    # Runs in every child made by Process.fork once enable_for_subprocesses is on. The child
    # reports quietly under its own name and is merged by the parent.
    def at_fork(&block)
      @at_fork = block if block
      @at_fork ||= lambda do |pid|
        ::SimpleCov.command_name "#{::SimpleCov.command_name} (subprocess: #{pid})"
        ::SimpleCov.print_error_status = false
        ::SimpleCov.formatter Formatter::SimpleFormatter
        ::SimpleCov.minimum_coverage 0
        ::SimpleCov.start
      end
    end

    def use_merging(use = nil)
      @use_merging = use unless use.nil?
      @use_merging = true unless defined?(@use_merging) && @use_merging == false
      @use_merging
    end

    # Seconds a stored result stays mergeable.
    def merge_timeout(seconds = nil)
      @merge_timeout = seconds if seconds.is_a?(Integer)
      @merge_timeout ||= 600
    end

    private

    def parse_filter(filter_argument, filter_proc)
      filter = filter_argument || filter_proc
      raise ArgumentError, 'Please specify either a filter or a block to filter with' unless filter

      Filter.build_filter(filter)
    end
  end
end
