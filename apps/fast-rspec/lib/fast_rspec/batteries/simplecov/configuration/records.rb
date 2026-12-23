# frozen_string_literal: true

module SimpleCov
  module Configuration
    # Files kept between runs, and the templates and tests that a report may include.
    module Records
      DEPRECATION_MODES = Deprecation::MODES
      DROP_BASELINES = %i[last_run median branch].freeze
      DEFAULT_VIEW_GLOBS = %w[app/views/**/*.{erb,haml,slim}].freeze

      attr_writer :baseline_file

      # :warn or :raise, for uses of a deprecated name.
      def deprecations(mode = nil)
        Deprecation.mode = mode if mode
        Deprecation.mode
      end

      # The floors that single files may not fall below. The :baseline format writes it.
      def baseline_file(path = nil)
        @baseline_file = path if path
        @baseline_file ||= Baseline::DEFAULT_FILENAME
      end

      # nil without a file.
      def baseline
        path = File.expand_path(baseline_file, root)
        return @baseline if @baseline_path == path

        @baseline_path = path
        @baseline = Baseline.read_if_exists(path)
      end

      # How many runs .history.json remembers; 0 turns it off.
      def history_limit(limit = nil)
        self.history_limit = limit unless limit.nil?
        @history_limit ||= 100
      end

      def history_limit=(limit)
        unless limit.is_a?(Integer) && limit >= 0
          raise ConfigurationError, "history_limit takes a non-negative integer, got #{limit.inspect}"
        end

        @history_limit = limit
      end

      # What maximum_drop compares with: the last run, the history's median, or this branch's last run.
      def drop_baseline(mode = nil)
        return @drop_baseline ||= :last_run if mode.nil?
        return @drop_baseline = mode if DROP_BASELINES.include?(mode)

        raise ConfigurationError, "drop_baseline takes one of #{DROP_BASELINES}, got #{mode.inspect}"
      end

      # Measures ERB, Haml and Slim templates, rendered or not.
      def cover_views(*globs)
        globs = globs.flatten.compact
        globs = DEFAULT_VIEW_GLOBS.dup if globs.empty?
        enable_eval
        @view_globs = globs
      end

      def view_globs = defined?(@view_globs) ? @view_globs : nil

      def view_coverage? = !view_globs.nil? && coverage_for_eval_enabled?
    end
  end
end
