# frozen_string_literal: true

require 'open3'

# In processes of their own: the version that ours behaves like is settled as it loads.
class MinitestTestTaskTest < Minitest::Test
  parallelize_me!

  LIB = File.expand_path('../../../lib', __dir__)
  RAKE = Gem.loaded_specs.fetch('rake').full_require_paths.first

  # Minitest 5 takes the variable for a number of threads, and its task keeps it from the suite.
  def test_a_pattern_in_n_is_for_every_task_and_for_the_first_under_minitest5
    assert_equal "-- -i /one/\n-- -i /one/\n", commands_of_two_tasks('6.1.0')
    assert_equal "-- -n /one/\n-- \n", commands_of_two_tasks('5.27.0')
  end

  private

  def commands_of_two_tasks(version)
    script = <<~RUBY
      Gem.loaded_specs['minitest'] = Gem::Specification.new('minitest', '#{version}')
      require 'minitest/test_task'
      %i[a b].each { |name| puts Minitest::TestTask.create(name).make_test_cmd[/-- .*/] }
    RUBY
    out, = Open3.capture2e({ 'N' => '/one/' }, RbConfig.ruby, "-I#{LIB}/compat", "-I#{LIB}", "-I#{RAKE}", '-e', script)
    out
  end
end
