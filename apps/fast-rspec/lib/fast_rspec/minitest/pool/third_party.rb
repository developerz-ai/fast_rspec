# frozen_string_literal: true

module FastRspec
  module MinitestPool
    # Reporters that expect more than the reporter protocol gives them: to share a process with
    # the tests.
    module ThirdParty
      # test-prof's, which measure what happens between prerecord and record. Command line options
      # turn them on as well as the variables that Detect knows.
      MEASURING = %w[EventProfReporter FactoryDoctorReporter MemoryProfReporter].freeze

      # Reads what the collector's hooks around the test have left in memory, and uploads it.
      BESIDE_TESTS = %w[Buildkite::TestCollector::MinitestPlugin::Reporter].freeze

      # Runs of minitest-reporters' before_test and after_test, which it calls around Test#run.
      # In a worker they would print from there, and know nothing of the tests before; the parent
      # makes the calls instead, when the result arrives.
      class TestHooks
        def self.find
          # Finding its plugin defines the module even where nobody uses the gem.
          installed = ::Minitest::Reporters.reporters if defined?(::Minitest::Reporters.reporters)
          new(installed) if installed
        end

        def initialize(reporters)
          @reporters = reporters
        end

        def silence = ::Minitest::Reporters.reporters = nil

        def restore = ::Minitest::Reporters.reporters = @reporters

        # The test stands in for the one that ran: it holds what its result says.
        def call(klass, result)
          test = klass.allocate
          test.name = result.name
          test.assertions = 0
          test.failures = []
          @reporters.each { |reporter| reporter.before_test(test) }
          test.assertions = result.assertions
          test.failures = result.failures
          test.time = result.time
          @reporters.each { |reporter| reporter.after_test(test) }
        end
      end

      module_function

      # Takes the reporters that belong in the process of the tests away from the parent.
      def move_to_workers(composite)
        moved, composite.reporters = composite.reporters.partition do |reporter|
          BESIDE_TESTS.include?(reporter.class.name)
        end
        moved
      end

      def needs_one_process?(composite)
        return true if Detect.measuring?
        return false unless defined?(::TestProf)

        composite.reporters.any? { |reporter| MEASURING.include?(reporter.class.name.to_s.split('::').last) }
      end
    end
  end
end
