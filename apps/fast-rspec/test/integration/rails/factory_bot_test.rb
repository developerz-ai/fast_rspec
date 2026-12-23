# frozen_string_literal: true

require_relative 'helper'

# Whether a project had factory_bot_rails, factory_bot alone or neither shows in its files only.
class RailsFactoryBotTest < Minitest::Test
  include RailsAppHelper

  FACTORIES = "FactoryBot.define { factory(:post) { title { 'made' } } }\n"
  POST_TEST = <<~RUBY
    require 'test_helper'
    class PostTest < ActiveSupport::TestCase
      include FactoryBot::Syntax::Methods
      test('made') { assert_equal 'made', create(:post).reload.title }
    end
  RUBY
  POST_SPEC = "it('is made') { expect(FactoryBot.create(:post).reload.title).to eq 'made' }"

  # As in an app made of components, which has no directory by one of the default names.
  def test_paths_in_the_settings_of_the_app
    ['paths = %w[packs/shop/factories]', "paths << 'packs/shop/factories' if defined?(FactoryBotRails)"].each do |paths|
      in_app('packs/shop/factories/posts.rb' => FACTORIES, 'test/models/post_test.rb' => POST_TEST) do
        configure("config.factory_bot.definition_file_#{paths}")

        assert_output(rails('test'), /1 runs, 1 assertions, 0 failures, 0 errors/)
      end
    end
  end

  # A helper that needs ours ahead of another gem's asks for it before there is any Rails.
  def test_settings_when_the_helper_loads_us_before_rails
    in_rspec_app('packs/shop/factories/posts.rb' => FACTORIES,
                 'spec/post_spec.rb' => spec("RSpec.describe(Post) { #{POST_SPEC} }")) do
      configure('config.factory_bot.definition_file_paths = %w[packs/shop/factories]')
      write('spec/spec_helper.rb', "require 'fast_rspec'\n#{read('spec/spec_helper.rb')}")

      assert_output(rspec, /1 example, 0 failures/)
    end
  end

  def test_factories_of_the_projects_own
    own = "class PostFactory\n  extend Defaults # of test/support\n  def self.make = Post.create!(defaults)\nend\n"

    in_app('test/factories/post_factory.rb' => own,
           'test/support/defaults.rb' => "module Defaults; def defaults = { title: 'own' }; end\n",
           'test/models/post_test.rb' => <<~RUBY) do
             require 'test_helper'
             Dir[File.expand_path('../{support,factories}/*.rb', __dir__)].sort.reverse_each { |file| require file }
             class PostTest < ActiveSupport::TestCase
               test('own') { assert_equal ['own', nil], [PostFactory.make.title, defined?(FactoryBotRails)] }
             end
           RUBY
      assert_output(rails('test'), /1 runs, 1 assertions, 0 failures, 0 errors/)
    end
  end

  # `gem 'factory_bot'` alone leaves the files in test/factories to the suite.
  def test_a_helper_that_requires_factory_bot_for_factories_of_its_own
    in_app('test/factories/post_factory.rb' => "class PostFactory\n  extend Defaults # of test/support\nend\n",
           'test/models/post_test.rb' => POST_TEST) do
      write('test/test_helper.rb', "#{read('test/test_helper.rb')}\nrequire 'factory_bot'\n#{FACTORIES}")

      assert_output(rails('test'), /1 runs, 1 assertions, 0 failures, 0 errors/)
    end
  end

  FINDS = 'RSpec.configure { |config| config.before(:suite) { FactoryBot.find_definitions } }'

  # What factory_bot asks for without factory_bot_rails.
  def test_a_suite_that_finds_its_definitions_itself
    in_rspec_app('spec/factories/posts.rb' => FACTORIES, 'spec/support/factory_bot.rb' => FINDS,
                 'spec/post_spec.rb' => spec("require 'support/factory_bot'\nRSpec.describe(Post) { #{POST_SPEC} }")) do
      assert_output(rspec, /1 example, 0 failures/)
    end
  end

  # The definitions are those of the engine, not of the app inside of its specs.
  def test_an_engine_that_finds_its_definitions_itself
    in_app do
      Dir.mktmpdir('fast_rspec_engine') do |engine|
        FileUtils.mkdir_p("#{engine}/spec")
        FileUtils.cp_r(@app, "#{engine}/spec/dummy")
        @app = engine
        write('spec/factories/posts.rb', FACTORIES)
        write('spec/rails_helper.rb', "require_relative 'dummy/config/environment'\nrequire 'rspec/rails'\n" \
                                      "ActiveRecord::Schema.verbose = false\nload Rails.root.join('db/schema.rb')\n" \
                                      "FactoryBot.find_definitions\n")
        write('spec/post_spec.rb', spec("RSpec.describe(Post) { #{POST_SPEC} }"))

        assert_output(rspec, /1 example, 0 failures/)
      end
    end
  end

  # factory_bot_rails loads them while the app boots.
  def test_a_mistake_in_a_definition_stops_the_boot
    in_rspec_app('spec/post_spec.rb' => spec("RSpec.describe(Post) { #{POST_SPEC} }")) do
      write('spec/factories/posts.rb', 'FactoryBot.define { factory(:post) { title { "a" }; oops! 1 } }')
      outcome = rspec

      assert_output(outcome, %r{An error occurred while loading \./spec/post_spec\.rb})
      assert_output(outcome, /undefined method 'oops!' in 'post' factory/)
      refute_predicate outcome, :success?
    end
  end

  private

  def configure(setting)
    file = 'config/application.rb'
    write(file, read(file).sub(/^( *)config\.eager_load.*\n/, "\\0\\1#{setting}\n"))
  end
end
