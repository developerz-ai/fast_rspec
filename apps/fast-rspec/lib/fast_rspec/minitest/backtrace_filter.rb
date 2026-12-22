# frozen_string_literal: true

module Minitest
  # Hides the framework's own frames.
  class BacktraceFilter
    OURS = %r{lib/fast_rspec/|lib/compat/minitest}
    MT_RE = %r{lib/minitest|#{OURS}|internal:warning}

    attr_accessor :regexp

    def initialize(regexp = MT_RE)
      self.regexp = regexp
    end

    def filter(backtrace)
      return ['No backtrace'] unless backtrace
      return backtrace.dup if $DEBUG || ENV['MT_DEBUG']

      user_code = ->(line) { !regexp.match?(line.to_s) }
      # Frames above ours are the test's; when an assertion raised, ours come first.
      kept = backtrace.take_while(&user_code)
      kept = backtrace.select(&user_code) if kept.empty?
      kept.empty? ? backtrace.dup : kept
    end
  end

  class << self
    attr_accessor :backtrace_filter

    def filter_backtrace(backtrace)
      filtered = backtrace_filter.filter(without_our_frames(backtrace))
      filtered.empty? ? backtrace.dup : filtered
    end

    private

    # Filters written by others look for lib/minitest and would show our files as the suite's.
    def without_our_frames(backtrace)
      return backtrace if backtrace.nil? || $DEBUG || ENV['MT_DEBUG']
      if backtrace_filter.is_a?(BacktraceFilter) && backtrace_filter.regexp.equal?(BacktraceFilter::MT_RE)
        return backtrace
      end

      frames = backtrace.reject { |line| BacktraceFilter::OURS.match?(line.to_s) }
      frames.empty? ? backtrace : frames
    end
  end

  self.backtrace_filter = BacktraceFilter.new
end
