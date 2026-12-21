# frozen_string_literal: true

require 'rspec/core/rake_task'

# `rake` runs the specs in place of Rails' own test task.
Rake::Task[:default].prerequisites.delete('test') if Rake::Task.task_defined?(:default)
task default: :spec

desc 'Run all specs in spec directory (excluding plugin specs)'
RSpec::Core::RakeTask.new(spec: 'spec:prepare')

namespace :spec do
  directories = Dir['spec/*/'].map { |path| path.delete_suffix('/') }
                              .reject { |path| Dir["#{path}/**/*_spec.rb"].empty? }

  # Undescribed tasks are not listed by `rake -T`: these are steps of others.
  # rubocop:disable Rake/Desc

  # `test:prepare` is Rails' hook for everything a run needs built: assets, the schema.
  task :prepare do
    ENV['RACK_ENV'] = ENV['RAILS_ENV'] = 'test'
    active_record = Rails.configuration.generators.options[:rails][:orm] == :active_record
    Rake::Task['test:prepare'].invoke if active_record && Rake::Task.task_defined?('test:prepare')
  end

  directories.each do |path|
    desc "Run the code examples in #{path}"
    RSpec::Core::RakeTask.new(File.basename(path) => 'spec:prepare') do |task|
      task.pattern = "./#{path}/**/*_spec.rb"
    end
  end

  # From Rails 8 on `rails stats` learns about specs from the Railtie.
  if Rails::VERSION::MAJOR < 8
    task :statsetup do
      require 'rails/code_statistics'
      directories.each do |path|
        name = "#{File.basename(path).singularize.capitalize} specs"
        STATS_DIRECTORIES << [name, path]
        CodeStatistics::TEST_TYPES << name
      end
    end
  end
  # rubocop:enable Rake/Desc
end

task stats: 'spec:statsetup' if Rake::Task.task_defined?('spec:statsetup')
