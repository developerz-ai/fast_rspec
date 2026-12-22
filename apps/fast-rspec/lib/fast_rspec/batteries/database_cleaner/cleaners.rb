# frozen_string_literal: true

require 'fast_rspec/batteries/database_cleaner/cleaner'
require 'fast_rspec/batteries/database_cleaner/safeguard'

module DatabaseCleaner
  # Every configured cleaner, keyed by [orm, options].
  class Cleaners < Hash
    def initialize(cleaners = {})
      super()
      replace(cleaners)
    end

    # Looks a cleaner up, registering it on first use.
    def [](orm, **options)
      raise ArgumentError, 'an ORM is required' if orm.nil?

      fetch([orm, options]) { |key| self[key] = Cleaner.new(orm, **options) }
    end

    def strategy = transform_values(&:strategy)

    def strategy=(strategy)
      each_value { |cleaner| cleaner.strategy = strategy }
      drop_duplicates
    end

    def start
      Safeguard.new.run
      each_value(&:start)
    end

    def clean
      Safeguard.new.run
      each_value(&:clean)
    end

    def cleaning(&block)
      Safeguard.new.run
      nested = values.reduce(block) { |inner, cleaner| proc { cleaner.cleaning(&inner) } }
      nested.call
    end

    def clean_with(*)
      Safeguard.new.run
      each_value { |cleaner| cleaner.clean_with(*) }
    end

    private

    # Equal cleaners would clean one database twice.
    def drop_duplicates
      seen = []
      select! { |_key, cleaner| seen.include?(cleaner) ? false : seen << cleaner }
    end
  end
end
