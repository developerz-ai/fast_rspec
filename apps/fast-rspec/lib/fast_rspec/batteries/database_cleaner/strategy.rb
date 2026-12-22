# frozen_string_literal: true

module DatabaseCleaner
  # Superclass of every adapter's strategies. Subclasses must implement `clean`.
  class Strategy
    attr_writer :db

    def initialize(options = nil)
      return unless options

      name = self.class.name.delete_prefix('DatabaseCleaner::').sub('::', ' ')
      raise ArgumentError, "No options are available for the #{name} strategy."
    end

    def db = @db ||= :default

    def start = nil

    def clean = raise(NotImplementedError, "#{self.class} does not implement #clean")

    def cleaning
      start
      yield
    ensure
      clean
    end
  end
end
