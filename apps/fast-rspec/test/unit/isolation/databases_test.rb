# frozen_string_literal: true

require 'fast_rspec/isolation'

class DatabasesTest < Minitest::Test
  VARIABLE = 'FAST_RSPEC_TEST_LED_URL'

  # In a worker the variable leads to its copy. What a test puts there is the test's.
  def test_what_a_variable_said_before_it_led_to_a_workers_copy
    databases = FastRspec::Isolation::Databases.dup
    before = databases.original(VARIABLE)
    ENV[VARIABLE] = 'postgres://localhost/app_test'
    databases.send(:lead_variables, { VARIABLE => 'postgres://localhost/app_test_0' })
    led = [ENV.fetch(VARIABLE), databases.original(VARIABLE), databases.original('PATH')]
    ENV[VARIABLE] = 'postgres://localhost/app_test_1'

    assert_nil(before)
    assert_equal(['postgres://localhost/app_test_0', 'postgres://localhost/app_test', nil], led)
    assert_nil(databases.original(VARIABLE))
  ensure
    ENV.delete(VARIABLE)
  end
end
