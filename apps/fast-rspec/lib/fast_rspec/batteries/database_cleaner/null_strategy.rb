# frozen_string_literal: true

module DatabaseCleaner
  # In place until a strategy is chosen; cleans nothing.
  class NullStrategy
    def start = nil

    def clean = nil

    def db=(_database); end

    def cleaning = yield
  end
end
