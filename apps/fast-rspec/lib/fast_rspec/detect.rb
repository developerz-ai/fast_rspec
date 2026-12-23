# frozen_string_literal: true

module FastRspec
  # What the host app has. Pure queries, no side effects — batteries decide what to do.
  module Detect
    # The variables that turn on test-prof's profilers and the statistics of its recipes.
    TEST_PROF = %w[
      ANYFIXTURE_REPORT EVENT_PROF FACTORY_DEFAULT_PROF FACTORY_DEFAULT_STATS FACTORY_DEFAULT_SUMMARY FDOC FPROF RD_PROF
      TAG_PROF TEST_MEM_PROF TEST_RUBY_PROF TEST_STACK_PROF TEST_VERNIER TPS_PROF
    ].freeze

    module_function

    def rails? = defined?(::Rails::Railtie) ? true : false
    def active_record? = defined?(::ActiveRecord::Base) ? true : false
    def rspec? = File.exist?('.rspec') || Dir.exist?('spec')
    def minitest? = Dir.exist?('test')
    def gem?(name) = Gem.loaded_specs.key?(name)

    # Whether something collects, in the memory of the process that runs the tests, what it reports
    # at the end. Of several workers each would report its part, or overwrite the others' file.
    def measuring?
      return true if defined?(::TestProf) && TEST_PROF.any? { |name| ENV.key?(name) }
      return true if defined?(::Knapsack) && ENV['KNAPSACK_GENERATE_REPORT'] == 'true'

      defined?(::KnapsackPro::Config::Env.single_batch_mode?) && ::KnapsackPro::Config::Env.single_batch_mode?
    end
  end
end
