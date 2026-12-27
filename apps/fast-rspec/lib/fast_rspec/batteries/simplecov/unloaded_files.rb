# frozen_string_literal: true

require 'fast_rspec/batteries/simplecov/namespace'

module SimpleCov
  # The files that `cover` and `track_files` ask for although nothing loaded them.
  module UnloadedFiles
    TEMPLATES = %w[.erb .haml .slim].freeze

    module_function

    # Those the globs of `cover` and `track_files` find, loaded or not.
    def tracked = without_templates(find([::SimpleCov.tracked_files, *::SimpleCov.cover_globs].compact))

    # Absolute paths, without those that a filter leaves out by path: they need not be read.
    def find(globs)
      root = ::SimpleCov.root
      paths = globs.flat_map { |glob| Dir.glob(glob, base: root) }.uniq.map { |path| File.expand_path(path, root) }
      skips = ::SimpleCov.filters.select { |filter| filter.respond_to?(:path_only?) && filter.path_only? }
      paths.reject { |path| SourceFile.new(path, {}).then { |file| skips.any? { |filter| filter.matches?(file) } } }
    end

    # Coverage of each file as if it had been loaded and nothing in it called.
    def simulate(paths, modes = enabled_modes)
      options = { lines: modes.include?('lines'), synthesize: (modes - ['lines']).any? }
      stubs = options[:lines] && !Coverage.respond_to?(:line_stub) ? StaticCoverageExtractor.line_stubs(paths) : {}
      paths.to_h { |path| [path, SimulateCoverage.call(path, stub: stubs[path], **options)] }
    end

    def enabled_modes
      { 'lines' => ::SimpleCov.line_coverage?, 'branches' => ::SimpleCov.branch_coverage?,
        'methods' => ::SimpleCov.method_coverage? }.select { |_mode, enabled| enabled }.keys
    end

    # They are no Ruby until ActionView has compiled them, which is what cover_views is for.
    def without_templates(paths)
      templates, others = paths.partition { |path| TEMPLATES.include?(File.extname(path)) }
      if templates.any?
        names = templates.map { |path| path.delete_prefix("#{::SimpleCov.root}/") }
        warn "[SimpleCov]: `cover` matched templates it cannot simulate (#{names.join(', ')}). " \
             'Add `cover_views` to measure templates.'
      end
      others
    end
  end
end
