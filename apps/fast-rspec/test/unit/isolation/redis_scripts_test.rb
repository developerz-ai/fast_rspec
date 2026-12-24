# frozen_string_literal: true

require 'test_helper'

# On servers: test/integration/isolation/redis_scripts_test.rb.
class RedisScriptsTest < Minitest::Test
  # JRuby and TruffleRuby have no Ractors, and so no error of theirs to rescue.
  def test_an_error_stays_what_it_is_on_every_engine
    assert_raises(NoMethodError) { FastRspec::Isolation::Redis::Scripts.digest(nil) }
  end
end
