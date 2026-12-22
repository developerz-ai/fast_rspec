# frozen_string_literal: true

# Module-level API that is not part of the DSL.
module FactoryBot
  extend Syntax::Default

  class << self
    def factories = Internal.factories
    def register_strategy(...) = Internal.register_strategy(...)
    def strategy_by_name(name) = Internal.strategy_by_name(name)
    def rewind_sequences = Internal.rewind_sequences
    def rewind_sequence(...) = Internal.rewind_sequence(...)
    def set_sequence(...) = Internal.set_sequence(...)

    # Every name an override of `attribute` stands for.
    def aliases_for(attribute)
      aliases.filter_map { |pattern, name| attribute.to_s.sub(pattern, name).to_sym if pattern.match?(attribute) } <<
        attribute
    end

    def build_stubbed_starting_id=(id)
      Strategy::Stub.next_id = id - 1
    end

    # FactoryBot.lint(factories = all, strategy: :create, traits: false, verbose: false)
    def lint(*args)
      options = Arguments.extract_options!(args)
      Linter.new(args.first || factories, **options).lint!
    end

    def find_definitions
      definition_file_paths.map { |path| File.expand_path(path) }.uniq.each do |path|
        load("#{path}.rb") if File.exist?("#{path}.rb")
        Dir[File.join(path, '**', '*.rb')].sort.each { |file| load(file) } if File.directory?(path) # rubocop:disable Lint/RedundantDirGlobSort -- Dir sorts per directory; the load order is by full path
      end
    end

    def reload
      Internal.reset_configuration
      Internal.register_default_strategies
      find_definitions
    end
  end
end
