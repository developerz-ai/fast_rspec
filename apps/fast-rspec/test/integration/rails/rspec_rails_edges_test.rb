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

  MESSAGES = <<~RUBY
    RSpec.describe 'Messages', type: :request do
      it('a') { expect(Post.create!(title: 'A')).to be_new_record }
      it('b') { expect(response).to have_http_status(200) }
      it('c') { expect(response).to have_http_status(:ok) }
      it('d') { expect(response).to have_http_status(:success) }
      it('e') { expect(1).to have_http_status(:success) }
    end
  RUBY

  # Not what one would expect of the first four, but what upstream says.
  def test_messages_are_those_of_upstream
    in_rspec_app('spec/requests/messages_spec.rb' => spec(MESSAGES)) do
      assert_equal(['expected nil to be a new record, but was persisted',
                    'expected the response to have status code 200 but it was nil',
                    'expected the response to have status code :ok (200) but it was',
                    'expected the response to have a success status code (2xx) but it was',
                    'expected a response object, but an instance of Integer was received'],
                   rspec('--order', 'defined').output.scan(/^ +(expected (?:nil|the|a) .*)/).flatten.map(&:strip))
    end
  end

  # As upstream, `with(nil)` and `with(false)` are no `with`. Unlike upstream, the mails are found.
  ARGUMENTS = <<~RUBY
    class NoteJob < ActiveJob::Base; def perform(*) = nil; end
    class NoteMailer < ActionMailer::Base
      def note(*) = mail(to: 'a@example.com', from: 'b@example.com', subject: 'Note', body: '')
    end

    RSpec.describe 'arguments' do
      before { ActiveJob::Base.queue_adapter = :test }

      it('nil') { expect { NoteJob.perform_later(1) }.to have_enqueued_job.with(nil) }
      it('false') { expect { NoteMailer.note(1).deliver_later }.to have_enqueued_mail(NoteMailer, :note).with(false) }
      it('nil and more') { expect { NoteJob.perform_later(1) }.not_to have_enqueued_job.with(nil, 1) }
      it('no method') { expect { NoteMailer.note(1).deliver_later }.to have_enqueued_mail(NoteMailer).with(1) }
      it('bang') { expect { NoteMailer.note(1).deliver_later! }.to have_enqueued_mail(NoteMailer, :note).with(1) }
    end
  RUBY

  def test_arguments_of_jobs_and_mails
    in_rspec_app('spec/jobs/arguments_spec.rb' => spec(ARGUMENTS)) do
      assert_output(rspec, '5 examples, 0 failures')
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
