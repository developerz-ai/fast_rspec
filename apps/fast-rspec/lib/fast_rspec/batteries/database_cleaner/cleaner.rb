# frozen_string_literal: true

require 'fast_rspec/batteries/database_cleaner'
require 'fast_rspec/batteries/database_cleaner/null_strategy'
require 'fast_rspec/batteries/database_cleaner/strategy'

module DatabaseCleaner
  class UnknownStrategySpecified < ArgumentError; end

  # One database of one ORM, and the strategy that cleans it.
  class Cleaner
    include Comparable

    # Public constants of an adapter module that are strategies, as the symbols users write.
    # `Base` is the conventional name of an adapter's shared superclass, not a strategy.
    def self.available_strategies(orm_module)
      strategies = orm_module.constants.select do |name|
        constant = orm_module.const_get(name)
        constant.is_a?(Class) && constant <= Strategy
      rescue LoadError, StandardError
        false # somebody else's broken autoload is not a strategy
      end
      strategies.map { |name| underscore(name) } - [:base]
    end

    def self.underscore(name) = name.to_s.gsub(/(?<=[a-z\d])(?=[A-Z])|(?<=[A-Z])(?=[A-Z][a-z])/, '_').downcase.to_sym
    private_class_method :underscore

    attr_reader :orm

    def initialize(orm, db: nil)
      @orm = orm
      self.db = db
    end

    def initialize_copy(source)
      super
      @strategy = source.strategy.dup
    end

    def <=>(other) = [orm, db] <=> [other.orm, other.db]

    def db = @db || :default

    def db=(database)
      @db = database
      assign_db(strategy, database)
    end

    def strategy = @strategy ||= NullStrategy.new

    # Accepts a strategy object, or a name with optional options: `:truncation`,
    # `[:truncation, { only: %w[users] }]`. nil is for no cleaning.
    def strategy=(args)
      FastRspec::Batteries::DatabaseCleaner.used_by_user!
      assign_strategy(*args)
    end

    # What an adapter picks as it loads; unlike `strategy=` it is no sign of user configuration.
    def default_strategy=(name)
      assign_strategy(name)
    end

    def start
      FastRspec::Batteries::DatabaseCleaner.used_by_user!
      strategy.start
    end

    def clean
      FastRspec::Batteries::DatabaseCleaner.used_by_user!
      strategy.clean
    end

    def cleaning(&)
      FastRspec::Batteries::DatabaseCleaner.used_by_user!
      strategy.cleaning(&)
    end

    # Cleans once with another strategy; the configured one stays in place.
    def clean_with(*)
      FastRspec::Batteries::DatabaseCleaner.used_by_user!
      build(*).tap(&:clean)
    end

    # A strategy of this cleaner's ORM, pointed at its database.
    def build(name, *)
      strategy_class(name).new(*).tap { |strategy| assign_db(strategy, db) }
    end

    private

    def assign_strategy(strategy = nil, *options)
      if strategy.is_a?(Symbol)
        @strategy = build(strategy, *options)
      elsif options.empty?
        @strategy = strategy
        assign_db(strategy, db)
      else
        raise ArgumentError, 'You must provide a strategy object, or a symbol for a known strategy ' \
                             'along with initialization params.'
      end
    end

    def assign_db(strategy, database)
      if strategy.respond_to?(:db=)
        strategy.db = database
      elsif database != :default
        raise ArgumentError, 'You must provide a strategy object that supports non default databases ' \
                             'when you specify a database'
      end
    end

    def strategy_class(name)
      adapter = DatabaseCleaner.const_get(camelize(orm))
      adapter.const_get(camelize(name))
    rescue NameError
      raise unless adapter

      raise UnknownStrategySpecified, "The '#{name}' strategy does not exist for the #{orm} ORM!  " \
                                      "Available strategies: #{self.class.available_strategies(adapter).join(', ')}"
    end

    def camelize(name)
      name.to_s.split('/').map { |part| part.split('_').map(&:capitalize).join }.join('::')
    end
  end
end
