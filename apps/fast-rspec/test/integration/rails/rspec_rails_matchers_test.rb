# frozen_string_literal: true

require_relative 'helper'

# What the matchers of rspec-rails for jobs, mails and broadcasts say, and what they count.
class RspecRailsMatchersTest < Minitest::Test
  include RailsAppHelper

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

  # `not_to` counted as `to` does, so two passed where one failed.
  NONE_AT_ALL = <<~RUBY
    class NoteJob < ActiveJob::Base; def perform(*) = nil; end
    class NoteMailer < ActionMailer::Base
      def note = mail(to: 'a@example.com', from: 'b@example.com', subject: 'Note', body: '')
    end

    RSpec.describe 'Two where there should be none', type: :job do
      before { ActionCable.server.config.cable = { 'adapter' => 'test' } }

      def refused(message) = raise_error(RSpec::Expectations::ExpectationNotMetError, message)

      it 'is about performed jobs' do
        two = -> { perform_enqueued_jobs { 2.times { NoteJob.perform_later(1) } } }
        expect { expect(&two).not_to have_performed_job(NoteJob).with(1) }
          .to refused('expected not to perform any jobs, with [1], but performed 2')
        expect { expect(NoteJob).not_to have_been_performed }.to refused(/any jobs, but performed 2/)
      end

      it 'is about broadcasts' do
        two = -> { 2.times { ActionCable.server.broadcast('news', 'text') } }
        expect { expect(&two).not_to have_broadcasted_to('news').with('text') }
          .to refused('expected not to broadcast any messages to news with "text", but broadcast 2')
      end

      it 'is about emails' do
        two = -> { 2.times { NoteMailer.note.deliver_now } }
        expect { expect(&two).not_to send_email }.to refused('Expected not to send an email but it was sent.')
        expect(&two).not_to send_email(subject: 'Other')
        expect { expect(&two).to send_email }.to refused(/More than 1 matching/)
      end
    end
  RUBY

  def test_negated_matchers_refuse_any_number
    in_rspec_app('spec/lib/none_spec.rb' => spec(NONE_AT_ALL)) do
      assert_output(rspec, '3 examples, 0 failures')
    end
  end
end
