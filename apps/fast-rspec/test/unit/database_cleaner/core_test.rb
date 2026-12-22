# frozen_string_literal: true

require 'fast_rspec/batteries/database_cleaner/core'

class DatabaseCleanerCoreTest < Minitest::Test
  # An adapter as third parties write them.
  module ::DatabaseCleaner
    module ToyOrm
      class Base < Strategy; end

      class Sweep < Base
        attr_reader :log

        def initialize(options = {}) # rubocop:disable Lint/MissingSuper -- super rejects options
          @log = options.fetch(:log, [])
        end

        def start = @log << [:start, db]
        def clean = @log << [:clean, db]
      end

      class DeepSweep < Sweep; end
    end
  end

  def test_cleaning_nests_every_cleaner_and_cleans_after_a_failure
    log = []
    cleaners = DatabaseCleaner::Cleaners.new
    %i[one two].each { |db| cleaners[:toy_orm, db: db].strategy = [:sweep, { log: log }] }
    begin
      cleaners.cleaning { raise 'test failed' }
    rescue RuntimeError
      log << :raised
    end

    assert_equal([%i[start two], %i[start one], %i[clean one], %i[clean two], :raised], log)
  end

  def test_nil_is_for_no_cleaning
    log = []
    cleaner = DatabaseCleaner::Cleaner.new(:toy_orm)
    cleaner.strategy = [:sweep, { log: log }]
    cleaner.strategy = nil
    cleaner.cleaning { log << :test }

    assert_equal [[:test], DatabaseCleaner::NullStrategy], [log, cleaner.strategy.class]
    assert_includes error_of(ArgumentError) { DatabaseCleaner::Cleaner.new(:toy_orm, db: :two).strategy = nil },
                    'You must provide a strategy object that supports non default databases'
  end

  def test_an_unknown_strategy_lists_the_known_ones
    message = error_of(DatabaseCleaner::UnknownStrategySpecified) do
      DatabaseCleaner::Cleaner.new(:toy_orm).strategy = :mop
    end

    assert(message.start_with?("The 'mop' strategy does not exist for the toy_orm ORM!  Available strategies: "),
           message)
    assert_equal(%w[deep_sweep sweep], message.split(': ').last.split(', ').sort)
  end

  def test_setting_one_strategy_for_all_drops_equal_cleaners
    cleaners = DatabaseCleaner::Cleaners.new
    cleaners[:toy_orm]
    cleaners[:toy_orm, db: :default]
    cleaners[:toy_orm, db: :other]
    cleaners.strategy = :sweep

    assert_equal(%i[default other], cleaners.values.map(&:db))
  end

  def test_an_adapters_default_is_not_the_users_choice
    battery = FastRspec::Batteries::DatabaseCleaner
    battery.instance_variable_set(:@used_by_user, nil)
    cleaner = DatabaseCleaner::Cleaner.new(:toy_orm)
    cleaner.default_strategy = :sweep
    before = battery.used_by_user?
    cleaner.clean

    assert_equal([false, true], [before, battery.used_by_user?])
  ensure
    battery.instance_variable_set(:@used_by_user, nil)
  end

  def test_the_safeguard_gets_past_a_rescue
    previous = ENV.fetch('DATABASE_URL', nil)
    ENV['DATABASE_URL'] = 'postgres://db.example.com/app'
    error = begin
      DatabaseCleaner::Cleaners.new.clean
    rescue StandardError
      :swallowed
    rescue Exception => e # rubocop:disable Lint/RescueException -- that it takes one is the point
      e.class
    end

    assert_equal(DatabaseCleaner::Safeguard::Error::RemoteDatabaseUrl, error)
  ensure
    ENV['DATABASE_URL'] = previous
  end

  def test_every_upstream_require_path_leads_to_ours
    compat = File.expand_path('../../../lib/compat', __dir__)
    adapters = {
      'active_record' => %w[base deletion transaction truncation version],
      'sequel' => %w[base deletion transaction truncation version],
      'redis' => %w[deletion version], 'mongo' => %w[deletion version], 'mongoid' => %w[deletion version]
    }
    core = %w[cleaner cleaners core cucumber deprecation null_strategy safeguard spec spec/database_helper
              spec/shared_examples strategy version].map { |name| "database_cleaner/#{name}" }
    paths = ['database_cleaner', 'database_cleaner-core', *core]
    adapters.each do |name, files|
      paths.push("database_cleaner-#{name}", "database_cleaner/#{name}", *files.map do |f|
        "database_cleaner/#{name}/#{f}"
      end)
    end
    paths.each do |path|
      target = File.read(File.join(compat, "#{path}.rb"))[/^require '(.+)'$/, 1]

      assert(File.file?(File.expand_path("../../../lib/#{target}.rb", __dir__)), "#{path} leads nowhere")
    end
  end

  private

  def error_of(expected)
    yield
    raise Minitest::Assertion, "expected #{expected}"
  rescue expected => e
    e.message
  end
end
