# frozen_string_literal: true

require 'digest'
require 'yaml'

module PublicSuites
  # An entry of projects.yml, where the keys are explained.
  class Project
    FILE = File.join(__dir__, 'projects.yml')
    DEFAULTS = {
      'repository' => nil, 'sha' => nil, 'copies' => nil, 'framework' => 'rspec', 'command' => nil, 'directory' => '.',
      'suite' => nil, 'env' => {}, 'services' => [], 'changes' => [], 'setup' => [], 'after_doctor' => [],
      'known' => {}, 'parallel' => nil, 'parallel_setup' => [], 'timeout' => 1800
    }.freeze
    # What makes a copy. The rest is about running a suite in it.
    COPY = %w[repository sha directory changes after_doctor].freeze

    def self.all(file = FILE)
      entries = YAML.safe_load_file(file)
      entries.map { |name, entry| new(name, entry, entries.fetch(entry.fetch('copies', name))) }
    end

    attr_reader :name

    # `copied` is the entry whose copies this one uses, itself as a rule.
    def initialize(name, entry, copied = entry)
      unknown = entry.keys - DEFAULTS.keys
      raise ArgumentError, "#{name}: unknown #{unknown.join(', ')}" if unknown.any?

      @name = name
      @copied = copied
      @entry = DEFAULTS.merge(copied.slice(*COPY), entry)
      # YAML makes a Hash of a line with a colon in it.
      line = [*changes, *setup, *after_doctor].find { |command| !command.is_a?(String) }
      raise ArgumentError, "#{name}: no command, quote it: #{line}" if line
    end

    %w[repository sha framework directory services changes setup after_doctor timeout].each do |key|
      define_method(key) { @entry[key] }
    end

    def copies = @entry['copies'] || name

    def suite = @entry['suite'] || directory

    def env = @entry['env'].transform_values(&:to_s)

    def known = @entry['known'].keys.map { |pattern| Regexp.new(pattern) }

    def command = (@entry['command'] || (rspec? ? 'bundle exec rspec' : 'bundle exec rake test')).split

    # How it runs its suite in parallel itself, or nil.
    def parallel(workers) = @entry['parallel'] && format(@entry['parallel'], workers: workers).split

    # What that needs once more, such as a database for each worker.
    def parallel_setup(workers) = @entry['parallel_setup'].map { |command| format(command, workers: workers) }

    def rspec? = framework == 'rspec'

    # Copies made from something else are of no use.
    def fingerprint
      about_runs = %w[known timeout command parallel parallel_setup suite setup services]
      Digest::SHA256.hexdigest(@copied.except(*about_runs).inspect)
    end
  end
end
