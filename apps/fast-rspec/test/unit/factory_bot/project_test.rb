# frozen_string_literal: true

require_relative 'support'

module FactoryBotTests
  # What it tells from a project's files: whether FactoryBot is used, and with factory_bot_rails.
  class ProjectTest < Case
    DEFINE = 'FactoryBot.define { factory(:user) }'
    INCLUDE = 'RSpec.configure { |config| config.include FactoryBot::Syntax::Methods }'
    FIND = 'config.before(:suite) { FactoryBot.find_definitions }'

    PROJECTS = {
      {} => [false, false],
      { 'spec/factories/user_factory.rb' => "# FactoryBot is not used here\nclass UserFactory; end" } => [false, false],
      { 'spec/factories/readme.md' => DEFINE, 'spec/models/user_spec.rb' => DEFINE } => [false, false],
      { 'spec/factories/admin/users.rb' => DEFINE } => [true, true],
      { 'test/factories.rb' => DEFINE } => [true, true],
      { 'spec/support/factories.rb' => INCLUDE } => [true, true],
      { 'config/initializers/generators.rb' => 'g.fixture_replacement :factory_bot' } => [true, true],
      { 'spec/factories/users.rb' => DEFINE, 'spec/rails_helper.rb' => FIND } => [true, false],
      { 'spec/factories/users.rb' => DEFINE, 'spec/rails_helper.rb' => "# #{FIND}" } => [true, true],
      { 'features/support/env.rb' => FIND } => [true, false],
      { 'test/test_helper.rb' => "require 'factory_bot'\n#{DEFINE}" } => [true, false],
      { 'test/test_helper.rb' => "require 'factory_bot_rails'\n#{INCLUDE}" } => [true, true],
      { 'spec/dummy/config/application.rb' => "config.factory_bot.definition_file_paths = ['a']",
        'spec/spec_helper.rb' => FIND } => [true, true],
      { 'packs/shop/lib/shop/engine.rb' => 'config.factory_bot.definition_file_paths = []' } => [true, true],
      { 'config/initializers/a.rb' => 'if defined?(FactoryBotRails)', 'spec/spec_helper.rb' => FIND } => [true, true]
    }.freeze

    def test_what_the_files_say
      Dir.mktmpdir do |dir|
        found = PROJECTS.keys.each_with_index.map do |files, index|
          files.each do |path, text|
            FileUtils.mkdir_p(File.dirname("#{dir}/#{index}/#{path}"))
            File.write("#{dir}/#{index}/#{path}", text)
          end
          Dir.mkdir("#{dir}/#{index}") if files.empty?
          index
        end
        script = "require 'fast_rspec/base'; project = FastRspec::Batteries::FactoryBot::Project; " \
                 "p(#{found}.map { |name| Dir.chdir(name.to_s) { [project.uses_it?, project.uses_rails_gem?] } })"

        assert_equal PROJECTS.values.inspect, ruby(script, chdir: dir)
      end
    end
  end
end
