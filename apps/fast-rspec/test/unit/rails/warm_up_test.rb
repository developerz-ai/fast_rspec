# frozen_string_literal: true

require 'open3'
require 'rbconfig'

# With stand-ins for Rails, in a process of its own; in apps it is a part of all that test/integration/rails runs.
class RailsWarmUpTest < Minitest::Test
  LIB = File.expand_path('../../../lib', __dir__)
  APP = <<~RUBY
    require 'fast_rspec'
    require 'fast_rspec/rails/warm_up'
    $warm = []
    module Rails
      def self.application = @application ||= Struct.new(:routes) { def initialized? = true }.new(self)
      def self.named_routes = {}.tap { |routes| routes.define_singleton_method(:names) { $warm << :routes } }
    end
    module I18n; def self.eager_load! = $warm << :translations; end
    module ActiveRecord
      Model = Struct.new(:name) do
        def abstract_class? = name.zero?
        def table_exists? = name != 1
        def define_attribute_methods = (sleep(0.02) && $warm << name)
      end
      module Base; def self.descendants = Array.new(12) { |number| Model.new(number) }; end
    end
    FastRspec::RailsWarmUp.install!
  RUBY

  def warmed(seconds)
    script = "#{APP} FastRspec::Runner::Hooks.run(:before_fork, 2, #{seconds}); p $warm"
    output, status = Open3.capture2e(RbConfig.ruby, "-I#{LIB}", '-e', script)

    assert_predicate status, :success?, output
    output.scan(/:?\w+/)
  end

  def test_all_models_that_are_loaded_are_warmed_for_a_long_run
    assert_equal [':routes', ':translations', *'2'..'11'], warmed(60)
  end

  # Each worker needs few of them, and would wait for all.
  def test_a_short_run_does_not_wait_for_every_model
    done = warmed(0.05)

    assert_equal [':routes', ':translations'], done.first(2)
    assert_operator done.size, :<, 8
  end
end
