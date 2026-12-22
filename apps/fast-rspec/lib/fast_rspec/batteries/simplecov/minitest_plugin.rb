# frozen_string_literal: true

module Minitest
  # Like upstream's plugin: reports from Minitest.after_run, once the tests are done and before
  # Minitest turns their result into the exit status.
  def self.plugin_simplecov_init(_options)
    # Something else, a gemspec for one, may define the constant without the library.
    return unless defined?(::SimpleCov) && ::SimpleCov.respond_to?(:at_exit_behavior)
    return if ::SimpleCov.external_at_exit?

    ::SimpleCov.external_at_exit = true
    after_run { ::SimpleCov.at_exit_behavior }
  end
end
