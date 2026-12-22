# frozen_string_literal: true

module FactoryBot
  # Runs factories (and optionally each of their traits) and reports the ones that raise.
  class Linter
    # One failed run.
    Failure = Struct.new(:location, :error) do
      def message = "* #{location} - #{error.message} (#{error.class.name})"
      def verbose_message = "#{message}\n  #{error.backtrace.join("\n  ")}\n"
    end
    private_constant :Failure

    def initialize(factories, strategy: :create, traits: false, verbose: false)
      @factories = factories
      @strategy = strategy
      @traits = traits
      @verbose = verbose
    end

    def lint!
      failures = @factories.flat_map { |factory| lint(factory) }
      return if failures.empty?

      report = failures.map(&(@verbose ? :verbose_message : :message)).join("\n")
      raise InvalidFactoryError, "The following factories are invalid:\n\n#{report}".strip
    end

    private

    def lint(factory)
      failures = [attempt(factory.name, factory.name)]
      # Read after the first run: compiling adds inherited and enum traits.
      if @traits
        factory.defined_traits_names.each do |trait|
          failures << attempt("#{factory.name}+#{trait}", factory.name, trait)
        end
      end
      failures.compact
    end

    def attempt(location, *arguments)
      in_transaction { FactoryBot.public_send(@strategy, *arguments) }
      nil
    rescue StandardError => e
      Failure.new(location, e)
    end

    def in_transaction
      return yield unless defined?(::ActiveRecord::Base)

      ::ActiveRecord::Base.transaction(joinable: false) do
        yield
        raise ::ActiveRecord::Rollback
      end
    end
  end
end
