# frozen_string_literal: true

require 'open3'

class OptionalHelpersTest < Minitest::Test
  LIB = File.expand_path('../../../lib', __dir__)

  module Upstream
    def travel(to, by: nil) = [:upstream, to, by, yield, secret]
    def stay = :upstream

    private

    def secret = :secret
  end

  COPY = FastRspec::Wiring::OptionalHelpers.of(Upstream)

  class Base
    def stay = :mine
    def tell = secret

    private

    def secret = :my_secret
  end

  def test_a_copy_does_what_the_original_does
    instance = Class.new { include COPY }.new

    assert_equal [:upstream, { a: 1 }, 2, 3, :secret], instance.travel({ a: 1 }, by: 2) { 3 }
    assert_equal :upstream, instance.stay
    refute_respond_to instance, :secret
  end

  def test_a_method_that_was_there_without_the_copy_comes_first
    assert_equal :mine, Class.new(Base) { include COPY }.new.stay
    assert_equal :my_secret, Class.new(Base) { include COPY }.new.tell
  end

  def test_the_original_wins_over_both_where_a_suite_includes_it
    assert_equal :upstream, Class.new(Base) { include COPY, Upstream }.new.stay
    assert_equal :upstream, Class.new(Base) { [COPY, Upstream].each { |helpers| include helpers } }.new.stay
    assert_equal :secret, Class.new(Base) { include COPY, Upstream }.new.tell
  end

  # In a process of its own, for its methods at the top level.
  def test_a_method_at_the_top_level_comes_first
    out, = Open3.capture2e(RbConfig.ruby, "-I#{LIB}", '-e', <<~RUBY)
      require 'fast_rspec/base'
      Upstream = Module.new { def stay(*) = :upstream }
      Test = Class.new { include FastRspec::Wiring::OptionalHelpers.of(Upstream) }
      p Test.new.stay
      def stay(*args, **options) = [args, options]
      p Test.new.stay({ a: 1 }), Test.new.stay(a: 1)
    RUBY

    assert_equal [:upstream, [[{ a: 1 }], {}], [[], { a: 1 }]].map { |line| "#{line.inspect}\n" }.join, out
  end
end
