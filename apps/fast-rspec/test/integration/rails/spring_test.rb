# frozen_string_literal: true

require_relative 'helper'

# Spring loads the app once and forks each command from there; our workers are forked from that.
class SpringTest < Minitest::Test
  include RailsAppHelper

  MODEL = "class Post < ApplicationRecord\n  def self.version = %d\nend\n"
  BODY = "File.write('seen.log', \"\#{Post.connection_db_config.database}\\n\", mode: 'a'); sleep 0.5"

  def test_rspec
    groups = Array.new(3) do |index|
      "RSpec.describe('#{index}') { it('is') { #{BODY}; expect(Post.version).to eq(1) } }\n"
    end

    in_rspec_app('app/models/post.rb' => format(MODEL, 1)) do
      write('spec/post_spec.rb', spec(groups.join))

      assert_follows_the_code('rspec', green: '3 examples, 0 failures', red: '3 examples, 3 failures')
    end
  end

  def test_rails_test
    classes = Array.new(3) do |index|
      "class Group#{index}Test < ActiveSupport::TestCase\n  test('is') { #{BODY}; assert_equal 1, Post.version }\nend\n"
    end

    in_app('app/models/post.rb' => format(MODEL, 1), 'test/post_test.rb' => "require 'test_helper'\n#{classes.join}") do
      write('test/test_helper.rb', "#{read('test/test_helper.rb')}\n" \
                                   "ActiveSupport::TestCase.parallelize(workers: 3, threshold: 1)\n")

      assert_follows_the_code('rails', 'test', green: '3 runs, 3 assertions, 0 failures',
                                               red: '3 runs, 3 assertions, 3 failures')
    end
  end

  private

  def assert_follows_the_code(*command, green:, red:)
    first = spring(*command)

    assert_passes(first)
    assert_output(first, green)
    # Three, unless one of the workers is so late that another has taken its test.
    assert_operator(read('seen.log').lines.uniq.size, :>, 1, 'the workers share a database')

    write('app/models/post.rb', format(MODEL, 2))
    changed = spring(*command)

    refute_predicate(changed, :success?, changed.output)
    assert_output(changed, red)
    assert_output(spring('status'), /spring app .* test mode/)
  ensure
    spring('stop')
  end

  def spring(*)
    run_command('bundle', 'exec', 'spring', *,
                env: { 'SPRING_SOCKET' => "#{@app}/spring.sock", 'FAST_RSPEC_WORKERS' => '3' })
  end
end
