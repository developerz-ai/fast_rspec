# frozen_string_literal: true

module Minitest
  # Least-squares fits. Each returns [a, b, R²] for its curve; the curved ones are straight
  # lines once x, y or both are on a log scale.
  module CurveFitting
    # y = a + b·x
    def fit_linear(inputs, times)
      a, b = __regression(inputs, times)
      [a, b, fit_error(inputs.zip(times)) { |x| a + (b * x) }]
    end

    # y = a + b·ln(x)
    def fit_logarithmic(inputs, times)
      a, b = __regression(__logs(inputs), times)
      [a, b, fit_error(inputs.zip(times)) { |x| a + (b * Math.log(x)) }]
    end

    # y = a·e^(b·x)
    def fit_exponential(inputs, times)
      a, b = __regression(inputs, __logs(times))
      [Math.exp(a), b, fit_error(inputs.zip(times)) { |x| Math.exp(a + (b * x)) }]
    end

    # y = a·x^b
    def fit_power(inputs, times)
      a, b = __regression(__logs(inputs), __logs(times))
      [Math.exp(a), b, fit_error(inputs.zip(times)) { |x| Math.exp(a) * (x**b) }]
    end

    # R² of the curve given by the block: 1 is a perfect fit.
    def fit_error(pairs)
      mean = sigma(pairs) { |_x, y| y } / pairs.size.to_f
      total = sigma(pairs) { |_x, y| (y - mean)**2 }
      residual = sigma(pairs) { |x, y| (yield(x) - y)**2 }
      1 - (residual / total)
    end

    def sigma(enum, &) = enum.sum(&)

    private

    def __logs(values) = values.map { |value| Math.log(value) }

    def __regression(inputs, times)
      count = inputs.size
      sum_x = sigma(inputs)
      sum_y = sigma(times)
      sum_xx = sigma(inputs) { |x| x * x }
      sum_xy = sigma(inputs.zip(times)) { |x, y| x * y }

      slope = ((count * sum_xy) - (sum_x * sum_y)) / ((count * sum_xx) - (sum_x**2)).to_f
      [(sum_y - (slope * sum_x)) / count, slope]
    end
  end
end
