# frozen_string_literal: true

require 'fast_rspec/isolation'
require 'fast_rspec/wiring/registry'
require_relative 'parallelize'
require_relative 'warm_up'
require_relative 'worker_hooks'

module FastRspec
  # Sets up ActiveSupport::TestCase, and with it every kind of Rails test, for our pool.
  module RailsTestCase
    module_function

    def prepare(test_case)
      # Rails' test case is loaded in RSpec runs as well, which have a setup of their own.
      return if defined?(::RSpec::Core::Runner)

      test_case.singleton_class.prepend(Parallelize)
      RailsWarmUp.install!
      Isolation.install!
      WorkerHooks.install!
      # Gems may load the test case while the app is still booting, even from a hook of this very
      # name, which without `run_once` would run ours twice.
      ::ActiveSupport.on_load(:after_initialize, run_once: true) { Wiring.install!(:minitest) }
    end
  end
end
