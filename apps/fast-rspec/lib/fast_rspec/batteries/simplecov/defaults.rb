# frozen_string_literal: true

# What `require 'simplecov'` sets up unless SIMPLECOV_NO_DEFAULTS is set.
require 'fast_rspec/batteries/simplecov/default_profiles'
require 'fast_rspec/batteries/simplecov/formatter'

# Upstream loads these for itself, and test helpers have come to rely on it.
{ ERB: 'erb', FileUtils: 'fileutils', JSON: 'json', Pathname: 'pathname' }.each do |name, path|
  autoload name, path
end

SimpleCov.formatter = SimpleCov::Formatter::HTMLFormatter
%w[bundler_filter hidden_filter root_filter test_frameworks].each { |name| SimpleCov.load_profile(name) }

# Test runners edit ARGV, so the command is remembered before they get to it.
SimpleCov::CommandGuesser.original_run_command = "#{$PROGRAM_NAME} #{ARGV.join(' ')}"
SimpleCov::CommandGuesser.original_program_name = $PROGRAM_NAME

FastRspec::Batteries::SimpleCov::ConfigFiles.load_global
FastRspec::Batteries::SimpleCov::ConfigFiles.load_project(SimpleCov.root)
