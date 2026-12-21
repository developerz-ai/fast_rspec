# frozen_string_literal: true

require_relative 'test'
require_relative 'spec'
require_relative 'curve_fitting'

module Minitest
  # Tests named bench_*, which time a block over growing inputs and check how the time grows.
  class Benchmark < Test
    include CurveFitting

    class << self
      attr_reader :io

      def run_one_method(_klass, _method_name, reporter)
        @io = reporter.io
        super
      end

      def runnable_methods = methods_matching(/^bench_/)

      # Input sizes. Override to change them.
      def bench_range = bench_exp(1, 10_000)

      def bench_exp(min, max, base = 10)
        first, last = [min, max].map { |size| (Math.log10(size) / Math.log10(base)).to_i }
        (first..last).map { |power| base**power }
      end

      def bench_linear(min, max, step = 10) = (min..max).step(step).to_a
    end

    def io = self.class.io

    # Prints the time taken for each size, then hands sizes and times to +validation+.
    def assert_performance(validation, &work)
      sizes = self.class.bench_range
      io.print name
      times = sizes.map do |size|
        GC.start
        started = Minitest.clock_time
        instance_exec(size, &work)
        (Minitest.clock_time - started).tap { |time| io.print format("\t%9.6f", time) }
      end
      io.puts

      validation[sizes, times]
    end

    # Constant time has no R² to speak of: the slope is what must be flat.
    def assert_performance_constant(threshold = 0.99, &)
      validation = proc do |sizes, times|
        fit_linear(sizes, times).tap { |_a, slope, _error| assert_in_delta 0, slope, 1 - threshold }
      end
      assert_performance(validation, &)
    end

    %i[exponential linear logarithmic power].each do |curve|
      define_method(:"assert_performance_#{curve}") do |threshold = 0.99, &work|
        assert_performance(validation_for_fit(curve, threshold), &work)
      end
    end

    def validation_for_fit(curve, threshold)
      proc do |sizes, times|
        __send__(:"fit_#{curve}", sizes, times).tap { |_a, _b, error| assert_operator error, :>=, threshold }
      end
    end
  end

  # Benchmark with the spec DSL: `describe 'my class Bench'`.
  class BenchSpec < Benchmark
    extend Spec::DSL

    class << self
      def bench(name, &) = define_method("bench_#{name.gsub(/\W+/, '_')}", &)

      # With a block, sets the input sizes.
      def bench_range(&block)
        return super unless block

        define_singleton_method(:bench_range, &block)
      end

      %i[constant exponential linear logarithmic power].each do |curve|
        define_method(:"bench_performance_#{curve}") do |name, threshold = 0.99, &work|
          bench(name) { __send__(:"assert_performance_#{curve}", threshold, &work) }
        end
      end
    end
  end

  Spec.register_spec_type(/Bench(mark)?$/, BenchSpec)
end
