# frozen_string_literal: true

require 'test_helper'
require 'open3'
require 'tmpdir'

# Constants of the batteries that a suite mentions without requiring them.
class BatteriesLookupTest < Minitest::Test
  parallelize_me!

  LIB = File.expand_path('../../lib', __dir__)

  # The second thread waits for the first one's `require`, which then returns false to it.
  # Our own files are loaded by then, as before the threads of a run: TruffleRuby lets a thread have a class whose
  # file another one is still loading.
  def test_threads_that_mention_a_constant_while_it_loads_all_get_it
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, 'vcr.rb'), "sleep 0.3\nmodule VCR; end\n")
      out, err, = Open3.capture3(RbConfig.ruby, "-I#{LIB}", '-e', <<~RUBY, dir)
        require 'fast_rspec'
        FastRspec::Autoloads.settle!
        $LOAD_PATH.unshift(ARGV[0])
        threads = Array.new(2) { Thread.new { VCR } }
        p threads.map { |thread| thread.value rescue $!.class }
      RUBY

      assert_equal "[VCR, VCR]\n", out, err
    end
  end

  # Upstream's gem would have been loaded by Bundler.require. Ruby asks nobody before it makes a module.
  def test_a_module_that_a_helper_opens_first_is_that_of_the_gem
    out, err = ruby(<<~RUBY)
      module Faker
        class Bank
          def self.ours = 'ours'
        end
        class Own < Base; end
      end
      module VCR
        EXTRA = 1
      end
      module WebMock
        module HttpLibAdapters
          class Mine < HttpLibAdapter; end
        end
      end
      p Faker::Bank.ours, Faker::Bank.name.class, Faker::Own.superclass, VCR.respond_to?(:configure)
      p WebMock::HttpLibAdapters::Mine.superclass, defined?(FactoryBot), defined?(DatabaseCleaner)
    RUBY

    assert_equal '"ours" String Faker::Base true WebMock::HttpLibAdapter nil nil', out.split.join(' '), err
    assert_empty err
  end

  def test_what_an_app_has_under_such_a_name_is_left_alone
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, 'faker.rb'), "module Faker; OWN = 1; end\n")
      out, err = ruby(<<~RUBY, dir)
        class VCR; end
        FactoryBot = Module.new { def self.name = 'mine' }
        autoload :Faker, File.join(ARGV[0], 'faker.rb')
        p VCR.class, Faker::OWN, $LOADED_FEATURES.grep(%r{fast_rspec/batteries/(?:vcr|faker)})
      RUBY

      assert_equal %w[Class 1 []], out.split, err
    end
  end

  def test_batteries_that_are_switched_off_are_not_loaded
    names = %w[factory_bot faker vcr webmock database_cleaner simplecov]
    out, err = ruby(<<~RUBY, env: { 'FAST_RSPEC_DISABLE' => names.join(',') })
      module Faker; end
      p Faker.constants, %i[FactoryBot VCR WebMock DatabaseCleaner SimpleCov].map { |name| Object.const_get(name) rescue 0 }
    RUBY

    assert_equal "[]\n[0, 0, 0, 0, 0]\n", out, err
  end

  # All are set up, for whatever a test may be the first to mention.
  def test_only_batteries_in_use_are_called_configured
    env = { 'FAST_RSPEC_DEBUG' => '1', 'FAST_RSPEC_WORKERS' => '1' }
    said = ['', 'p WebMock, DatabaseCleaner'].map do |mentioned|
      ruby("#{mentioned}\nFastRspec::Batteries.install!(seed: 1)", env: env)[1].lines(chomp: true)
    end

    assert_equal [['fast_rspec: 1 worker, as asked for'],
                  ['fast_rspec: 1 worker, as asked for', 'fast_rspec: webmock: configured',
                   'fast_rspec: database_cleaner: configured']], said
  end

  private

  def ruby(code, *, env: {})
    Open3.capture3(env, RbConfig.ruby, '-w', "-I#{LIB}/compat", "-I#{LIB}", '-e', "require 'fast_rspec'\n#{code}", *)
  end
end
