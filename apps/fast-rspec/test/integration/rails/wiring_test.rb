# frozen_string_literal: true

require_relative 'helper'

# Third-party gems set up without a line in the app's test helper.
class RailsWiringTest < Minitest::Test
  include RailsAppHelper

  SHOULDA = <<~RUBY
    require 'test_helper'

    class PostTest < ActiveSupport::TestCase
      should validate_presence_of(:title)

      context 'a post' do
        should 'fail' do
          assert_equal 1, 2
        end
      end
    end
  RUBY

  def test_shoulda_with_minitest
    in_app('test/models/post_test.rb' => SHOULDA) do
      outcome = rails('test')

      assert_output(outcome, /2 runs, 2 assertions, 1 failures, 0 errors/)
      assert_output(outcome, %r{^bin/rails test test/models/post_test\.rb:\d+$})
    end
  end

  def test_shoulda_can_be_turned_off
    in_app('test/models/post_test.rb' => SHOULDA) do
      outcome = rails('test', env: { 'FAST_RSPEC_DISABLE' => 'shoulda', 'FAST_RSPEC_DEBUG' => '1' })

      assert_output(outcome, /wired capybara/)
      refute_output(outcome, /wired shoulda/)
    end
  end

  SYSTEM = <<~RUBY
    require 'test_helper'

    class ApplicationSystemTestCase < ActionDispatch::SystemTestCase
      driven_by :rack_test
    end

    %w[One Two Three].each do |name|
      Object.const_set("\#{name}Test", Class.new(ApplicationSystemTestCase) do
        test 'visits' do
          Post.create!(title: name)
          visit '/posts'
          assert_selector 'li', text: name, count: 1
          File.write('ports.log', [Capybara.server_port, Capybara.app_host, Capybara.save_path].inspect + "\\n", mode: 'a')
          sleep 0.3
        end
      end)
    end
  RUBY

  def test_capybara_gets_a_port_and_a_directory_per_worker
    in_app('test/system/posts_test.rb' => SYSTEM) do
      write('test/test_helper.rb', <<~RUBY)
        #{read('test/test_helper.rb')}
        require 'capybara/rails'
        Capybara.server_port = 9900
        Capybara.app_host = 'http://localhost:9900'
        ActiveSupport::TestCase.parallelize(workers: 3, threshold: 0)
      RUBY

      assert_passes(rails('test:all'))
      seen = read('ports.log').lines(chomp: true).sort
      expected = Array.new(3) do |id|
        [9900 + id, "http://localhost:#{9900 + id}", File.join(File.realpath(@app), "tmp/capybara/w#{id}")].inspect
      end

      assert_equal(expected, seen.map { |line| line.sub('#<Pathname:', '') })
    end
  end

  # Suites from before fast_rspec do this by hand.
  def test_a_port_that_a_parallelize_setup_block_gives_stays
    in_app('test/system/posts_test.rb' => SYSTEM) do
      write('test/test_helper.rb', <<~RUBY)
        #{read('test/test_helper.rb')}
        require 'capybara/rails'
        ActiveSupport::TestCase.parallelize_setup do |worker|
          Capybara.server_port = 9900 + worker
          Capybara.app_host = "http://localhost:\#{Capybara.server_port}"
        end
        ActiveSupport::TestCase.parallelize(workers: 3, threshold: 0)
      RUBY

      assert_passes(rails('test:all'))
      assert_equal(%w[9900 9901 9902], read('ports.log').lines.map { |line| line[/\d+/] }.sort)
    end
  end

  # A suite that pushes to a real Redis has to keep doing so.
  SIDEKIQ = <<~RUBY
    require 'test_helper'

    class SidekiqTest < ActiveSupport::TestCase
      test 'stays in the mode the project chose' do
        assert defined?(::Sidekiq)
        assert_empty $LOADED_FEATURES.grep(%r{/sidekiq/testing.rb})
      end
    end
  RUBY

  def test_sidekiq_is_left_alone
    in_app('test/jobs/sidekiq_test.rb' => SIDEKIQ) { assert_passes(rails('test')) }
  end

  DEVISE = <<~RUBY
    require 'test_helper'

    class SignInTest < ActionDispatch::IntegrationTest
      test 'has the helpers' do
        assert_respond_to self, :sign_in
      end
    end
  RUBY

  OWN_SIGN_IN = <<~RUBY
    require 'test_helper'

    class ActiveSupport::TestCase
      def sign_in(user) = "in: \#{user}"
    end

    class OwnSignInTest < ActionDispatch::IntegrationTest
      test('is the one of the project') { assert_equal 'in: a', sign_in(:a) }
    end
  RUBY

  def test_devise_helpers
    in_app('test/integration/sign_in_test.rb' => DEVISE) { assert_passes(rails('test')) }
    in_app('test/integration/own_sign_in_test.rb' => OWN_SIGN_IN) { assert_passes(rails('test')) }
  end
end
