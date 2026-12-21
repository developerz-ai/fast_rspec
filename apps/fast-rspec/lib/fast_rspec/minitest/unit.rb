# frozen_string_literal: true

require_relative '../minitest'

# minitest 4 names, for suites that never migrated. Loaded by MT_COMPAT=1.
MiniTest = Minitest unless defined?(MiniTest)

module Minitest
  class Unit
    VERSION = Minitest::VERSION

    class TestCase < Minitest::Test
      def self.inherited(klass)
        warn "MiniTest::Unit::TestCase is now Minitest::Test. From #{caller(1..1).first}"
        super
      end
    end

    def self.autorun
      warn "MiniTest::Unit.autorun is now Minitest.autorun. From #{caller(1..1).first}"
      Minitest.autorun
    end

    def self.after_tests(&)
      warn "MiniTest::Unit.after_tests is now Minitest.after_run. From #{caller(1..1).first}"
      Minitest.after_run(&)
    end
  end
end
