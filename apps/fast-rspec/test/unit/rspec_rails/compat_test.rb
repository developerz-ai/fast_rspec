# frozen_string_literal: true

# Without Rails nothing of rspec-rails can load, so this looks at the files alone; that none of
# upstream's are used is checked in an app, by test/integration/rails.
class RspecRailsCompatTest < Minitest::Test
  LIB = File.expand_path('../../../lib', __dir__)
  EXAMPLE_GROUPS = %w[
    channel controller feature helper job mailbox mailer model rails request routing system view
  ].map { |type| "example/#{type}_example_group" }
  MATCHERS = %w[
    action_cable action_cable/have_broadcasted_to action_cable/have_streams action_mailbox active_job base_matcher
    be_a_new be_new_record be_valid have_enqueued_mail have_http_status have_rendered redirect_to relation_match_array
    routing_matchers send_email
  ].map { |name| "matchers/#{name}" }
  # Every file of rspec-rails 8.1 that an app or a gem can require.
  PATHS = ['rspec-rails', 'rspec/rails', *%w[
    active_record adapters configuration example extensions extensions/active_record/proxy feature_check
    file_fixture_support fixture_file_upload_support fixture_support matchers vendor/capybara version view_assigns
    view_path_builder view_rendering view_spec_methods
  ].concat(EXAMPLE_GROUPS, MATCHERS).map { |path| "rspec/rails/#{path}" }].freeze
  GENERATORS = %w[
    authentication channel controller feature generator helper install job mailbox mailer model request scaffold system
    view
  ].freeze

  def assert_path_exists(path) = assert(File.file?(path), "#{path} is not there")

  def test_every_path_leads_to_a_file_of_ours
    PATHS.each do |path|
      targets = File.read("#{LIB}/compat/#{path}.rb").scan(/^require '([^']+)'/).flatten

      assert_predicate targets, :any?, "#{path} requires nothing"
      targets.each { |target| assert_path_exists "#{LIB}/#{target}.rb" }
    end
  end

  def test_the_rake_tasks_are_there
    assert_path_exists "#{LIB}/compat/rspec/rails/tasks/rspec.rake"
  end

  def test_every_generator_has_its_templates
    GENERATORS.each do |name|
      directory = "#{LIB}/generators/rspec/#{name}"
      templates = File.read("#{directory}/#{name}_generator.rb").scan(/\btemplate '([^']+)'/).flatten

      templates.each { |template| assert_path_exists "#{directory}/templates/#{template}.tt" }
    end
  end
end
