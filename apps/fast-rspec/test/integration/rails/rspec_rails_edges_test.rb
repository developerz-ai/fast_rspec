# frozen_string_literal: true

require_relative 'helper'

# Where a project's own methods, errors and failures meet what rspec-rails and we add.
class RspecRailsEdgesTest < Minitest::Test
  include RailsAppHelper

  # As in a support file, where projects define shortcuts of their own.
  OWN_HELPERS = <<~RUBY
    def freeze_time = :mine
    def travel_to(place) = place
    def sign_in(user) = "in: \#{user}"
    def login_as(user) = "as: \#{user}"

    RSpec.describe 'Helpers at the top level', type: :request do
      it 'are not replaced by ours' do
        expect([freeze_time, travel_to(:home), sign_in(:a), login_as(:b)]).to eq([:mine, :home, 'in: a', 'as: b'])
      end
    end

    RSpec.describe 'Helpers that the suite includes' do
      include ActiveSupport::Testing::TimeHelpers

      it 'win over both' do
        freeze_time
        expect(Time.now).to eq(Time.now)
      end
    end
  RUBY

  BLOCK_THAT_RAISES = <<~RUBY
    class BoomJob < ActiveJob::Base
      def perform = raise(KeyError, 'the real problem')
    end

    RSpec.describe BoomJob, type: :job do
      it 'says what a job raised' do
        expect { perform_enqueued_jobs { described_class.perform_later } }
          .to raise_error(Minitest::UnexpectedError, /KeyError: the real problem/)
      end
    end
  RUBY

  def test_own_methods_at_the_top_level_win_and_errors_inside_of_assertions_are_named
    in_rspec_app('spec/lib/helpers_spec.rb' => spec(OWN_HELPERS),
                 'spec/jobs/boom_job_spec.rb' => spec(BLOCK_THAT_RAISES)) do
      outcome = rspec

      assert_passes(outcome)
      assert_output(outcome, /3 examples, 0 failures/)
    end
  end

  EXECUTOR = <<~RUBY
    class Current < ActiveSupport::CurrentAttributes; attribute :user; end
    EVENTS = []
    Rails.application.executor.to_run { EVENTS << :run }
    Rails.application.executor.to_complete { EVENTS << :complete }

    RSpec.configure do |config|
      config.around do |example|
        EVENTS << :around
        Current.user = 'Ada'
        example.run
      end
    end

    RSpec.describe('An executor', order: :defined) do
      it('encloses the hooks of the configuration') { expect(EVENTS).to eq(EXPECTED) }
      it('comes again for each example') { expect(EVENTS.count(:run)).to eq(EXPECTED.count(:run) * 2) }
    end

    RSpec.describe('Current attributes', type: :request) do
      it('keep what such a hook has set') { expect(Current.user).to eq(EXPECTED.include?(:run) ? 'Ada' : nil) }
    end
  RUBY

  # `load_defaults` has the setting switched on since 7.0, and nobody may have thought of the suite.
  def test_examples_run_in_the_executor_if_the_project_says_so
    setting = 'config.active_support.executor_around_test_case ='
    { "# #{setting} true" => %i[around], "#{setting} false" => %i[around],
      "#{setting} true" => %i[run around] }.each do |line, expected|
      in_rspec_app('spec/lib/executor_spec.rb' => spec("EXPECTED = #{expected}\n#{EXECUTOR}"),
                   'config/environments/test.rb' => "Rails.application.configure do\n#{line}\nend\n") do
        assert_output(rspec('--order', 'defined'), '3 examples, 0 failures')
      end
    end
  end

  # A job has an execution of its own, inside of that of the example. Rails 8.1 can nest them, and does so once its
  # test case is loaded: in an app where nothing needs that, nobody has switched it on.
  def test_what_an_example_has_set_outlives_a_job_in_it
    skip if rails_version < Gem::Version.new('8.1')

    current = <<~RUBY
      class Current < ActiveSupport::CurrentAttributes; attribute :user; end
      ActiveSupport::ExecutionContext.nestable = false
      RSpec.describe 'Current' do
        it 'stays' do
          Current.user = 'Ada'
          Rails.application.executor.wrap { expect(Current.user).to be_nil }
          expect(Current.user).to eq('Ada')
        end
      end
    RUBY
    in_rspec_app('spec/lib/current_spec.rb' => spec(current), 'config/environments/test.rb' =>
                 'Rails.application.configure { config.active_support.executor_around_test_case = true }') do
      assert_output(rspec, '1 example, 0 failures')
    end
  end

  PATHS = <<~RUBY
    RSpec.describe 'posts/index', type: :view do
      it 'knows the extra parameters in its links' do
        controller.extra_params = { id: 7 }
        render inline: '<%= url_for(action: :show, only_path: true) %>'
        expect(rendered).to eq('/posts/7')
      end

      it 'finds files from any directory, and so do the fixtures of Active Storage' do
        Dir.chdir('/') { expect(file_fixture('a.txt').read).to eq('text') }
        expect(ActiveStorage::FixtureSet.file_fixture_path).to eq(file_fixture_path)
      end

      it 'gives them to a class that makes factories, too' do
        factory = Class.new { include RSpec::Rails::FileFixtureSupport }.new
        expect(factory.file_fixture('a.txt')).to eq(file_fixture('a.txt'))
      end
    end
  RUBY

  def test_paths_of_views_and_of_file_fixtures
    in_rspec_app('spec/views/posts/index.html.erb_spec.rb' => spec(PATHS), 'spec/fixtures/files/a.txt' => 'text',
                 'config/routes.rb' => 'Rails.application.routes.draw { resources :posts }') do
      assert_output(rspec, '3 examples, 0 failures')
    end
  end

  # No group here has a type, so nothing has loaded Rails' test cases before.
  NAMES_OF_TEST_CASES = <<~RUBY
    RSpec.configuration.warnings = true

    RSpec.describe 'What the files of the test cases define on the side' do
      rails_82_or_newer = Rails.gem_version.release >= Gem::Version.new('8.2')

      it 'has the connection of a channel' do
        if rails_82_or_newer
          expect(ActionCable::Channel.const_defined?(:ConnectionStub, false)).to be(false)
          expect(ActionCable::Channel.const_defined?(:ChannelStub, false)).to be(false)
          expect(ActionCable::Connection.const_defined?(:TestRequest, false)).to be(false)
          expect(ActionCable::Connection.const_defined?(:TestConnection, false)).to be(false)

          socket_class = ActionCable::Connection::TestSocket
          socket = socket_class.new(socket_class.build_request('/cable'))
          server = ActionCable::Connection::TestServer.new(ActionCable.server)
          connection_class = Class.new(ActionCable::Connection::Base) { identified_by :current_user }
          connection = connection_class.new(server, socket)
          connection.current_user = 'Ada'
          expect(ActionCable::Channel::ChannelExt.instance_methods).to include(:stream_names)
        else
          expect(ActionCable::Connection::TestRequest).to be < ActionDispatch::TestRequest
          expect(ActionCable::Connection::TestConnection.instance_methods).to include(:request)
          connection = ActionCable::Channel::ConnectionStub.new(current_user: 'Ada')
          expect(ActionCable::Channel::ChannelStub.instance_methods).to include(:streams)
        end
        expect(connection.current_user).to eq('Ada')
      end

      it 'has the helpers for mails that come in' do
        expect(Class.new { include ActionMailbox::TestHelper }.new).to respond_to(:create_inbound_email_from_mail)
      end

      it 'has the errors of a controller' do
        if rails_82_or_newer
          expect(ActionController.autoload?(:InvalidAuthenticityToken)).to be_nil
          expect(ActionController::InvalidCrossOriginRequest).to be < ActionController::ActionControllerError
          expect(ActionController::InvalidAuthenticityToken).to eq(ActionController::InvalidCrossOriginRequest)
        else
          expect(ActionController::InvalidAuthenticityToken.new).to be_a(ActionController::ActionControllerError)
        end
        expect(ActionController::MissingRenderer).to be < LoadError
      end

      it 'has the assertions' do
        extend ActiveSupport::Testing::Assertions, Rails::Dom::Testing::Assertions
        assert_difference(-> { Post.count }) { Post.create!(title: 'One') }
      end

      it 'does not claim what this Rails lacks' do
        expect(defined?(ActiveSupport::Testing::EventReporterAssertions).nil?)
          .to eq(Rails.gem_version.release < Gem::Version.new('8.1'))
      end

      it 'leaves the test cases whole' do
        test_cases = [ActionController, ActionView, ActionMailer, ActionCable::Channel, ActionCable::Connection]
        expect(test_cases.map { |owner| owner::TestCase::Behavior }).to all(be_a(Module))
      end
    end
  RUBY

  def test_what_test_cases_define_on_the_side_is_there_for_specs_of_any_type
    in_rspec_app('spec/lib/names_spec.rb' => spec(NAMES_OF_TEST_CASES)) do
      outcome = rspec('--order', 'defined')

      assert_passes(outcome)
      assert_output(outcome, /6 examples, 0 failures/)
      refute_output(outcome, /circular|Expected .* to define .* but it didn't/)
    end
  end

  CABLE_SPECS = <<~'RUBY'
    module ApplicationCable
      class Connection < ActionCable::Connection::Base
        identified_by :current_user

        def connect
          self.current_user = request.params.fetch('user')
        end
      end
    end

    class MessagesChannel < ActionCable::Channel::Base
      def subscribed
        stream_from "messages:#{current_user}" unless params[:quiet]
      end
    end

    class OtherConnection < ApplicationCable::Connection; end

    RSpec.describe MessagesChannel, type: :channel do
      it 'subscribes using a stubbed identifier' do
        stub_connection(current_user: 'Ada')
        subscribe
        expect(subscription).to be_confirmed
        expect(subscription).to have_stream_from('messages:Ada')
        expect(subscription).not_to have_stream_from('messages:Bob')
      end

      it 'can subscribe without starting streams' do
        subscribe(quiet: true)
        expect(subscription).not_to have_streams
      end

      if respond_to?(:tests_connection)
        context 'with a selected connection class' do
          tests_connection OtherConnection

          it 'uses that class for the stub' do
            stub_connection(current_user: 'Ada')
            expect(connection).to be_a(OtherConnection)
          end
        end
      end
    end

    RSpec.describe OtherConnection, type: :channel do
      it 'infers the connection under test' do
        connect(params: { user: 'Ada' })
        expect(connection).to be_a(OtherConnection)
        expect(connection.current_user).to eq('Ada')
      end
    end
  RUBY

  def test_typed_cable_specs_connect_subscribe_and_match_streams
    in_rspec_app('spec/channels/messages_spec.rb' => spec(CABLE_SPECS),
                 'config/cable.yml' => "test:\n  adapter: test\n") do
      outcome = rspec
      count = rails_version.release >= Gem::Version.new('8.2') ? 4 : 3

      assert_passes(outcome)
      assert_output(outcome, "#{count} examples, 0 failures")
    end
  end
end
