# frozen_string_literal: true

require 'test_helper'

# On servers: test/integration/isolation/redis_scripts_test.rb.
class RedisScriptsTest < Minitest::Test
  # JRuby and TruffleRuby have no Ractors, and so no error of theirs to rescue.
  def test_an_error_stays_what_it_is_on_every_engine
    assert_raises(NoMethodError) { FastRspec::Isolation::Redis::Scripts.digest(nil) }
  end

  # What Ractors write down is read when the worker ends, and a pipe holds only so much.
  def test_no_ractor_waits_for_somebody_to_read
    skip unless Process.respond_to?(:fork)

    assert_operator noted_by_ractors(5_000), :>, 100
  end

  private

  def noted_by_ractors(count)
    reader, writer = IO.pipe
    pid = fork do
      ractors = FastRspec::Isolation::Redis::Ractors
      ractors.prepare(Struct.new(:prefix).new('a:'))
      count.times { |port| ractors.write_down('a:', :Middleware, { host: 'localhost', port: port }) }
      writer.puts ractors.servers.size
      exit!
    end
    writer.close

    assert reader.wait_readable(20), 'it waits'
    reader.gets.to_i
  ensure
    Process.kill(:KILL, pid) && Process.wait(pid) if pid
  end
end
