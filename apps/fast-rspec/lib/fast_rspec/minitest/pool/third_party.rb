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

        def call(klass, name)
          test = klass.allocate
          test.name = name
          %i[before_test after_test].each do |hook|
            @reporters.each { |reporter| reporter.public_send(hook, test) }
          end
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
