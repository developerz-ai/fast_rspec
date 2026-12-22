# frozen_string_literal: true

require 'fast_rspec/batteries/simplecov/namespace'

module SimpleCov
  # A floor per file: a file may be poorly covered, but not worse than when the floor was set.
  # +entries+: project path => criterion => Floor.
  class Baseline
    DEFAULT_FILENAME = '.simplecov_baseline.yml'
    HEADER = <<~TEXT
      # Coverage floors, one per file. A file that falls below its own fails the run; a file that
      # is not listed has the limits of the configuration. Written by the :baseline format, which
      # raises floors and removes files that are gone, but never lowers one.
    TEXT
    KEYS = { 'lines' => :line, 'branches' => :branch, 'methods' => :method }.freeze
    private_constant :HEADER, :KEYS

    # +missed+ (may be nil) lets a file pass that lost covered lines but has no more missed ones.
    Floor = Data.define(:percent, :missed)
    Outcome = Data.define(:baseline, :tightened, :pruned, :regressed, :unchanged)

    attr_reader :entries

    def self.read_if_exists(path)
      return unless File.exist?(path)

      require 'yaml'
      Parser.new(path).call
    end

    def self.read(path)
      Deprecation.warn('`SimpleCov::Baseline.read` is deprecated. Replace with `read_if_exists`.')
      read_if_exists(path)
    end

    # +current+: project path => criterion => { percent:, missed: }.
    def self.generate(current)
      new(current.transform_values { |criteria| criteria.transform_values { |floor| Floor.new(**floor) } })
    end

    def initialize(entries)
      @entries = entries
    end

    def entry_for(project_filename) = entries[project_filename]

    def floor_for(project_filename, criterion) = entries.dig(project_filename, criterion)

    def covers?(project_filename, criterion) = floor_for(project_filename, criterion) ? true : false

    # Floors raised to what the files reach now, without the files that are gone.
    def ratchet(current)
      now = Baseline.generate(current)
      files = entries.keys.group_by { |file| verdict(file, now.entry_for(file)) }
      kept = entries.keys - files.fetch(:pruned, [])
      floors = kept.to_h { |file| [file, now.entry_for(file) ? raised(file, now.entry_for(file)) : entries[file]] }
      files[:tightened] = tightened_files(floors)
      Outcome.new(baseline: Baseline.new(floors),
                  **%i[tightened pruned regressed unchanged].to_h { |name| [name, files.fetch(name, [])] })
    end

    def to_yaml
      require 'yaml'
      document = entries.sort.to_h do |file, floors|
        [file, floors.to_h { |criterion, floor| [KEYS.key(criterion), floor.to_h.compact.transform_keys(&:to_s)] }]
      end
      HEADER + YAML.dump(document).delete_prefix("---\n")
    end

    private

    def tightened_files(floors)
      floors.keys.reject { |file| floors[file] == entries[file] }
    end

    def verdict(file, now)
      return File.exist?(File.expand_path(file, ::SimpleCov.root)) ? :unchanged : :pruned unless now

      below = entries.fetch(file).any? do |criterion, floor|
        reached = now[criterion] or next
        reached.percent < floor.percent && (floor.missed.nil? || reached.missed > floor.missed)
      end
      return :regressed if below

      raised(file, now) == entries.fetch(file) ? :unchanged : :tightened
    end

    def raised(file, now)
      entries.fetch(file).merge(now) do |_criterion, floor, reached|
        missed = floor.missed.nil? ? nil : [floor.missed, reached.missed].compact.min
        Floor.new(percent: [floor.percent, reached.percent].max, missed: missed)
      end
    end

    # Reads the file, which people edit: a number alone is a floor for lines.
    class Parser
      def initialize(path)
        @path = path
      end

      def call
        files = YAML.safe_load_file(@path)
        invalid(' must map file paths to floors') unless files.is_a?(Hash)

        Baseline.new(files.to_h { |file, floors| [file.to_s, entry(file, floors)] })
      rescue Psych::Exception => e
        invalid(" is not valid YAML: #{e.message}")
      end

      private

      def entry(file, floors)
        return { line: Floor.new(percent: floors, missed: nil) } if floors.is_a?(Numeric)

        invalid(": entry for #{file} must be a number or a criteria Hash") unless floors.is_a?(Hash)
        floors.to_h { |key, floor| [criterion(file, key), floor(file, floor)] }
      end

      def criterion(file, key)
        KEYS[key.to_s] ||
          invalid(": unknown criterion #{key.inspect} for #{file} (expected lines, branches, or methods)")
      end

      def floor(file, floor)
        percent, missed = floor.is_a?(Hash) ? floor.values_at('percent', 'missed') : [floor]
        invalid(": floor for #{file} needs a numeric percent") unless percent.is_a?(Numeric)
        invalid(": missed count for #{file} must be an integer") unless missed.nil? || missed.is_a?(Integer)

        Floor.new(percent: percent, missed: missed)
      end

      def invalid(problem) = raise(ConfigurationError, "baseline file #{@path}#{problem}")
    end
    private_constant :Parser
  end
end
