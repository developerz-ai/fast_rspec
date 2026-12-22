# frozen_string_literal: true

require_relative 'support'
require 'fast_rspec/batteries/factory_bot_rails/definition_file_paths'
require 'fast_rspec/batteries/factory_bot_rails/file_fixture_support'
require 'fast_rspec/batteries/factory_bot_rails/generator'

module FactoryBotTests
  # The parts that need no Rails; the railtie itself is covered by the demo app.
  class RailsTest < Case
    Generators = Struct.new(:options, :calls) do
      def fixture_replacement(*args) = calls << [:fixture_replacement, *args]
      def test_framework(*args) = calls << [:test_framework, *args]
    end
    Config = Struct.new(:app_generators)

    def test_generators_write_factories_where_the_framework_looks
      assert_equal [[:fixture_replacement, :factory_bot, { dir: 'spec/factories' }]],
                   configured(rails: { test_framework: :rspec })
      assert_equal [[:test_framework, :test_unit, { fixture: false, fixture_replacement: :factory_bot }]],
                   configured(rails: { test_framework: :test_unit })
      assert_equal [], configured(rails: { test_framework: :rspec, factory_bot: false })
    end

    def test_file_fixtures_come_from_the_test_on_the_same_thread
      runner = Class.new { include FactoryBotRails::FileFixtureSupport }
      test = Struct.new(:name) { def file_fixture(path) = "#{name}/#{path}" }
      runner.file_fixture_support = test.new('main')
      other = Thread.new do
        inherited = runner.new.file_fixture('a')
        runner.file_fixture_support = test.new('other')
        [inherited, runner.new.file_fixture('a')]
      end.value

      assert_equal ['main/a', 'other/a', 'main/a'], [*other, runner.new.file_fixture('a')]
    end

    def test_a_thread_a_test_starts_answers_for_that_test
      runner = Class.new { include FactoryBotRails::FileFixtureSupport }
      test = Struct.new(:name) { def file_fixture(path) = "#{name}/#{path}" }
      set = Thread::Queue.new
      go = Thread::Queue.new
      first = Thread.new do
        runner.file_fixture_support = test.new('first')
        set << true
        go.pop
        Thread.new { runner.new.file_fixture('a') }.value
      end
      set.pop
      Thread.new { runner.file_fixture_support = test.new('second') }.join
      go << true

      assert_equal 'first/a', first.value
    end

    def test_only_existing_definition_paths_are_watched
      Dir.mktmpdir do |dir|
        Dir.mkdir(File.join(dir, 'factories'))
        File.write(File.join(dir, 'shared.rb'), '')
        paths = FactoryBotRails::DefinitionFilePaths.new([File.join(dir, 'factories'), File.join(dir, 'shared')])

        assert_equal [File.join(dir, 'shared.rb')], paths.files
        assert_equal({ File.join(dir, 'factories') => [:rb] }, paths.directories)
        assert_equal [false, true], [FactoryBotRails::DefinitionFilePaths.new(["#{dir}-nope"]).any?, paths.any?]
      end
    end

    private

    def configured(options)
      generators = Generators.new(options, [])
      FactoryBotRails::Generator.new(Config.new(generators)).run
      generators.calls
    end
  end
end
