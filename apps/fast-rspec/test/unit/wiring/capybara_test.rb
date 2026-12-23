# frozen_string_literal: true

require 'open3'

# With stand-ins for the gems, in a process of its own: test/integration/rails has the real ones.
class CapybaraWiringTest < Minitest::Test
  parallelize_me!

  LIB = File.expand_path('../../../lib', __dir__)
  STAND_INS = <<~RUBY
    require 'fast_rspec/base'
    module Capybara
      class << self
        attr_accessor :server_port, :app_host, :save_path
        def server_host = '10.0.0.5'
        def session_pool = {}
      end
    end
    module WebMock
      Config = Struct.new(:allow)
      Config.define_singleton_method(:instance) { @instance ||= new }
    end
  RUBY

  # Another server may have the same port.
  def test_the_port_of_a_worker_is_moved_in_what_names_its_own_server
    own = %w[localhost:9910 http://127.0.0.1:9910 https://[::1]:9910 10.0.0.5:9910 http://app.test:9910/ localhost]
    others = ['api.example.test:9910', 'http://notlocalhost:9910', 'localhost:99100', /:9910/]

    assert_moved 'http://app.test', own, others
    assert_moved 'http://[2001:db8::1]', %w[[2001:db8::1]:9910 http://[2001:db8::1]:9910], %w[[2001:db8::2]:9910]
  end

  private

  def assert_moved(app_host, own, others)
    out, status = Open3.capture2e(RbConfig.ruby, "-I#{LIB}", '-e', <<~RUBY)
      #{STAND_INS}
      Capybara.server_port = 9910
      Capybara.app_host = '#{app_host}:9910'
      WebMock::Config.instance.allow = #{(own + others).inspect}
      FastRspec::Wiring::Capybara.isolate_workers
      FastRspec::Runner::Hooks.run(:worker_boot, 1)
      p Capybara.server_port, Capybara.app_host, WebMock::Config.instance.allow
    RUBY

    assert_predicate status, :success?, out
    assert_equal "9911\n\"#{app_host}:9911\"\n#{own.map { |place| place.sub('9910', '9911') } + others}\n", out
  end
end
