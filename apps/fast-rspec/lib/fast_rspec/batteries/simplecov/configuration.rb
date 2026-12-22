# frozen_string_literal: true

require 'fast_rspec/batteries/simplecov/namespace'

module SimpleCov
  # The settings DSL. SimpleCov itself extends it; a plain object may include it. It has the names
  # of 0.22 and of 1.x: an old name does what its replacement does, and says so once.
  module Configuration
    base = 'fast_rspec/batteries/simplecov/configuration'
    autoload :CoverageCriterion, "#{base}/coverage_criterion"
    autoload :Criteria,          "#{base}/criteria"
    autoload :Filters,           "#{base}/filters"
    autoload :Formatting,        "#{base}/formatting"
    autoload :Merging,           "#{base}/merging"
    autoload :Records,           "#{base}/records"
    autoload :Thresholds,        "#{base}/thresholds"
    autoload :Unprovided,        "#{base}/unprovided"

    include Criteria
    include Filters
    include Formatting
    include Merging
    include Records
    include Thresholds
    include Unprovided

    attr_writer :command_name

    # Every setting that takes an optional value reads without one and writes with one.
    def root(root = nil)
      self.root = root if root || !defined?(@root)
      @root
    end

    # nil is the working directory.
    def root=(root)
      @coverage_path = nil unless @coverage_path_chosen
      @root = File.expand_path(root || Dir.getwd)
    end

    def coverage_dir(dir = nil)
      self.coverage_dir = dir if dir || !defined?(@coverage_dir)
      @coverage_dir
    end

    def coverage_dir=(dir)
      @coverage_path = nil unless @coverage_path_chosen
      @coverage_dir_chosen = true if dir
      @coverage_dir = dir || 'coverage'
    end

    # Absolute. Whoever writes there creates it, except when it is chosen here.
    def coverage_path(path = nil)
      self.coverage_path = path if path
      @coverage_path ||= File.expand_path(coverage_dir, root)
    end

    def coverage_path=(path)
      require 'fileutils'
      @coverage_path_chosen = true
      @coverage_path = File.expand_path(path)
      FileUtils.mkdir_p(@coverage_path)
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

    def profiles = @profiles ||= Profiles.new

    def adapters
      Deprecation.warn('#adapters is deprecated. Use #profiles instead.')
      profiles
    end

    # A block with a parameter gets the configuration and keeps its own self.
    def configure(&block)
      raise ArgumentError, 'configuration block required' unless block

      block.parameters.empty? ? FastRspec::Batteries::SimpleCov::Dsl.evaluate(self, &block) : yield(self)
      self
    end

    # Without a block: what to run at exit, which is nothing when there is nothing to report.
    def at_exit(&block)
      @at_exit = block if block
      return @at_exit if @at_exit
      return proc {} unless active_session?

      @at_exit = proc do
        result = ::SimpleCov.result
        result.format! if result && ::SimpleCov.merge_finalization_owner?
      end
    end

    def active_session? = ::SimpleCov.result? || coverage_running?

    def coverage_running? = defined?(Coverage) ? Coverage.running? : false

    # Runs in every child process once merge_subprocesses is on. The child reports quietly under
    # its own name and is merged by the parent. The name has the child's number, not its pid: the
    # next run's children must replace these entries, not add to them. Suites that call this for
    # their own workers pass a name, which 0.22 used and they may look for.
    def at_fork(&block)
      @at_fork = block if block
      @at_fork ||= lambda do |name_or_pid|
        child = name_or_pid.is_a?(String) ? name_or_pid : ::SimpleCov.subprocess_serial
        ::SimpleCov.command_name "#{::SimpleCov.command_name} (subprocess: #{child})"
        ::SimpleCov.print_errors false
        ::SimpleCov.formatter Formatter::SimpleFormatter
        ::SimpleCov.minimum_coverage 0
        ::SimpleCov.start
      end
    end
  end
end
