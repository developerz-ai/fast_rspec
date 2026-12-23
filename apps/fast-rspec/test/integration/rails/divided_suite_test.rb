# frozen_string_literal: true

require_relative 'helper'

# `rails test` on several machines, each with a part of the suite.
class DividedSuiteTest < Minitest::Test
  include RailsAppHelper

  # Few enough tests for a class to stay whole, but for Rails' `parallelize`, which deals them out one by one.
  LONG = <<~RUBY
    require 'test_helper'

    class LongTest < ActiveSupport::TestCase
      12.times { |n| test("number \#{n}") { assert Post.create!(title: n.to_s) } }
    end
    class ShortTest < ActiveSupport::TestCase
      test('one') { assert_empty Post.all }
    end
  RUBY

  # A machine with one worker runs its part in one process and never starts Rails' executor. It has to know as well
  # as the others that the class is divided, or tests are lost.
  def test_a_long_class_is_divided_whatever_the_number_of_cores = assert_divided(':number_of_processors')

  # As `Etc.nprocessors` has it.
  def test_a_long_class_is_divided_whatever_number_of_workers_is_given = assert_divided('Integer(ENV["CORES"])')

  private

  def assert_divided(workers)
    in_app('test/models/long_test.rb' => LONG) do
      write('test/test_helper.rb', <<~RUBY)
        #{read('test/test_helper.rb')}
        ActiveSupport::TestCase.parallelize threshold: 5, workers: #{workers}
      RUBY
      ran = [1, 2, 3].map { |number| tests_of_part("#{number}/3", cores: number) }

      assert_equal 13, ran.flatten.uniq.size, ran.inspect
      assert_equal [4, 4, 5], ran.map(&:size).sort
    end
  end

  def tests_of_part(part, cores:)
    env = { 'FAST_RSPEC_WORKERS' => cores.to_s, 'CORES' => cores.to_s, 'FAST_RSPEC_PARTITION' => part }
    outcome = rails('test', '-v', env: env)

    assert_passes(outcome)
    outcome.output.scan(/^((?:Long|Short)Test#test_\S+) = /).flatten
  end
end
