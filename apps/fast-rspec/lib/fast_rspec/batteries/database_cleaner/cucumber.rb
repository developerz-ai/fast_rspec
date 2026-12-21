# frozen_string_literal: true

Around do |_scenario, block|
  DatabaseCleaner.cleaning(&block)
end
