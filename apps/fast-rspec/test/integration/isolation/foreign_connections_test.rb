# frozen_string_literal: true

require_relative 'helper'

# Connections that C extensions have made while the suite loaded. Active Record's are ours to close.
class ForeignConnectionsTest < Minitest::Test
  include IsolationHelper

  def test_postgresql
    config = postgres('frs_raw_test')

    assert_mentioned(config) do
      PG.connect(host: config['host'], port: config['port'], user: config['username'],
                 password: config['password'], dbname: 'postgres')
    end
  end

  def test_mysql
    config = mysql('frs_raw_test')

    assert_mentioned(config) do
      Trilogy.new(**config.slice('host', 'port', 'username', 'password').transform_keys(&:to_sym))
    end
  end

  private

  # Once for one kept by hand, whether or not it has been used, and not at all without.
  def assert_mentioned(config, &connect)
    err = [nil, connect].map do |by_hand|
      capture_subprocess_io do
        in_project do
          create_database(config)
          define_users
          client = by_hand&.call
          client&.query('SELECT 1')
          run_workers(workers: 2, units: 2) && client&.close
          nil
        end
      end.last
    end

    mention = "a C extension, pg say, has a connection to #{config['host']}:#{config['port']} open"

    assert_equal '', err.first
    assert_equal 1, err.last.scan(mention).size
  end
end
