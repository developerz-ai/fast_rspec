# frozen_string_literal: true

module FastRspec
  module MinitestPool
    # Reporters that expect more than the reporter protocol gives them: to share a process with
    # the tests.
    module ThirdParty
      # test-prof measures what happens between prerecord and record. (Its TagProf only reads
      # results, unless it also counts events.)
      MEASURING = %w[EventProfReporter FactoryDoctorReporter MemoryProfReporter].freeze
      # And these profile the whole process.
      PROFILERS = %w[TEST_STACK_PROF TEST_VERNIER TEST_RUBY_PROF FPROF TAG_PROF_EVENT].freeze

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

      def needs_one_process?(composite)
        return false unless defined?(::TestProf)

        PROFILERS.any? { |name| ENV.key?(name) } ||
          composite.reporters.any? { |reporter| MEASURING.include?(reporter.class.name.to_s.split('::').last) }
      end
    end
  end
end
