# frozen_string_literal: true

module FastRspec
  class Doctor
    # Tools that look for upstream's gems in the bundle, by name, and do nothing without. A line with
    # `require: false` is enough for them, and leaves the tests to us.
    class Tools
      DATADOG = %w[datadog-ci ddtrace].freeze

      # `suites` has the names of the frameworks that the project has tests for.
      def initialize(bundle, suites:, editor:, rails:)
        @bundle = bundle
        @gems = suites.map { |suite| suite == 'rspec' ? 'rspec-core' : suite }
        @editor = editor || in_bundle?('ruby-lsp')
        @rails = rails
      end

      # By the name of the gem whose line has to stay, the tool that looks for it.
      def wanted
        @wanted ||= { **(datadog? ? @gems.to_h { |gem| [gem, 'Datadog CI'] } : {}),
                      **(ruby_lsp? ? { 'minitest' => 'the Ruby LSP' } : {}) }
      end

      # Without Datadog's no test of a run is recorded, and nothing says so. `bundle` is what is left
      # without the replaced gems.
      def missing(bundle)
        return [] unless datadog?

        (@gems - bundle.needs.keys).map do |gem|
          "add `gem '#{gem}', require: false` to the Gemfile: Datadog CI looks for it, and records no test without"
        end
      end

      def hints
        return [] if !ruby_lsp? || @bundle.named.include?('minitest')

        ["  the Ruby LSP shows its Run and Debug buttons once `gem 'minitest', require: false` is in the Gemfile"]
      end

      private

      def datadog? = DATADOG.any? { |gem| in_bundle?(gem) }

      # In a Rails app it goes by bin/rails.
      def ruby_lsp? = @editor && !@rails && @gems.include?('minitest')

      def in_bundle?(gem) = @bundle.needs.key?(gem) || @bundle.named.include?(gem)
    end
  end
end
