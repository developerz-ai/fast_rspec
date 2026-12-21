# frozen_string_literal: true

require_relative 'helper'

# rspec-rails as an app meets it: installed by its generator, run by `rspec` and by rake.
# rubocop:disable-next Minitest/MultipleAssertions -- booting an app is slow, so each test looks at a run from all sides
class RspecRailsTest < Minitest::Test
  include RailsAppHelper

  def in_rspec_app(files = {})
    in_app(files) do
      FileUtils.rm_rf(File.join(@app, 'test'))
      # Rails knows the test framework by the spec directory, or by the gem if it is there.
      FileUtils.mkdir_p(File.join(@app, 'spec'))

      assert_passes(rails('generate', 'rspec:install'))
      yield
    end
  end

  def empty_spec(subject) = "RSpec.describe(#{subject}) { it('is') { expect(1).to eq(1) } }"
  def spec(body) = "require 'rails_helper'\n\n#{body}"

  def test_generated_scaffold_specs_pass
    in_rspec_app do
      generated = rails('generate', 'scaffold', 'Comment', 'body:string')

      assert_passes(generated)
      %w[models/comment requests/comments routing/comments_routing views/comments/index.html.erb].each do |path|
        assert_output(generated, %r{create\s+spec/#{path}_spec\.rb})
      end
      # What the generated model and request specs leave for the developer to fill in is pending.
      migrated = rails('db:migrate')

      assert_passes(migrated)
      outcome = rspec

      assert_passes(outcome)
      assert_output(outcome, /\d{2} examples, 0 failures, \d+ pending/)
    end
  end

  def test_every_generator_writes_a_spec
    in_rspec_app do
      { 'model' => 'models/thing', 'job' => 'jobs/thing_job', 'mailer' => 'mailers/thing_mailer',
        'channel' => 'channels/thing_channel', 'mailbox' => 'mailboxes/thing_mailbox',
        'helper' => 'helpers/thing_helper',
        'rspec:system' => 'system/things', 'rspec:request' => 'requests/things',
        'rspec:view' => 'views/things/show' }.each do |generator, path|
        arguments = generator == 'rspec:view' ? %w[things show] : ['thing']

        assert_output(rails('generate', generator, *arguments), %r{create\s+spec/#{path}\w*(?:\.\w+)*\.rb})
      end
      assert_output(run_command('ruby', '-wc', *Dir.chdir(@app) { Dir['spec/**/*_spec.rb'] }), /Syntax OK/)
    end
  end

  TYPES = <<~RUBY
    RSpec.describe 'Types' do
      it 'has no type here' do |example|
        expect(example.metadata[:type]).to be_nil
      end
    end
  RUBY

  MODEL_SPEC = <<~RUBY
    RSpec.describe Post do
      2.times do |index|
        it "rolls back \#{index}" do |example|
          expect(example.metadata[:type]).to eq(:model)
          expect { Post.create!(title: 'A') }.to change(Post, :count).from(0).to(1)
          expect(Post.new).not_to be_valid
        end
      end
    end
  RUBY
  REQUEST_SPEC = <<~RUBY
    RSpec.describe 'Posts', type: :request do
      it 'creates' do
        post '/posts', params: { title: 'From a spec' }
        expect(response).to redirect_to('/posts')
        follow_redirect!
        expect(response).to have_http_status(:ok)
        expect(response.body).to include('From a spec')
      end
    end
  RUBY

  def test_types_transactions_and_matchers
    in_rspec_app('spec/models/post_spec.rb' => spec(MODEL_SPEC), 'spec/posts_spec.rb' => spec(REQUEST_SPEC),
                 'spec/lib/types_spec.rb' => spec(TYPES)) do
      write('spec/rails_helper.rb', read('spec/rails_helper.rb').sub(
                                      '# config.infer_spec_type', 'config.infer_spec_type'
                                    ))
      outcome = rspec

      assert_passes(outcome)
      assert_output(outcome, /4 examples, 0 failures/)
      assert_output(rspec(env: { 'FAST_RSPEC_WORKERS' => '2' }), /4 examples, 0 failures/)
    end
  end

  def test_rake_spec
    in_rspec_app('spec/models/post_spec.rb' => spec(empty_spec('Post, type: :model')),
                 'spec/lib/other_spec.rb' => spec(empty_spec("'Other'"))) do
      assert_output(run_command('rake', 'spec'), /2 examples, 0 failures/)
      assert_output(run_command('rake', 'spec:models'), /1 example, 0 failures/)
    end
  end

  def test_pending_migrations_stop_the_run
    in_rspec_app('spec/models/post_spec.rb' => spec(empty_spec('Post'))) do
      write('db/migrate/20260201000000_add_more.rb', <<~RUBY)
        class AddMore < ActiveRecord::Migration[7.2]
          def change = add_column(:posts, :more, :string)
        end
      RUBY
      outcome = rspec

      refute_predicate(outcome, :success?)
      assert_output(outcome, /Migrations are pending/)
    end
  end

  def test_rails_knows_the_spec_directory
    in_rspec_app('spec/models/post_spec.rb' => "# TODO: write one\n") do
      assert_output(rails('notes'), %r{spec/models/post_spec\.rb:\n.*TODO.*write one})
      assert_output(rails('stats'), /Model specs/)
      assert_output(rails('runner', 'puts ActionMailer::Base.preview_paths'), %r{/spec/mailers/previews$})
    end
  end

  BROWSER_SPEC = <<~RUBY
    RSpec.describe 'A page', type: :system do
      3.times do |index|
        it "opens \#{index}" do
          visit '/posts'
          expect(page.evaluate_script('1 + 1')).to eq(2)
          File.write('browsers.log', "\#{Process.pid} \#{page.driver.browser.process.pid}\\n", mode: 'a')
        end
      end
    end
  RUBY

  # Without a word about drivers: cuprite is in the bundle.
  def test_a_worker_keeps_one_browser_and_quits_it
    skip unless %w[google-chrome chromium chrome].any? { |name| system('which', name, out: File::NULL) }
    files = %w[a b c d].to_h { |name| ["spec/system/#{name}_spec.rb", spec(BROWSER_SPEC)] }
    in_rspec_app(files) do
      assert_passes(rspec(env: { 'FAST_RSPEC_WORKERS' => '2' }))
      visits = read('browsers.log').lines(chomp: true)
      workers, browsers = visits.uniq.map(&:split).transpose

      assert_equal([12, 2, 2], [visits.size, workers.uniq.size, browsers.size])
      assert_equal([], browsers.select { |pid| File.exist?("/proc/#{pid}") })
    end
  end

  # Only what a run uses is loaded, and none of it from upstream.
  def test_what_a_run_loads
    script = spec(<<~RUBY)
      RSpec.describe Post, type: :model do
        it 'is ours' do
          upstream = %r{/gems/(?:rspec-\\w+|minitest|webmock|vcr|faker|factory_bot\\w*|database_cleaner\\S*|simplecov)-[\\d.]+/}
          expect($LOADED_FEATURES.grep(upstream)).to be_empty
          types = $LOADED_FEATURES.filter_map { |path| path[%r{rspec/rails/example/(\\w+)_example_group}, 1] }
          expect(types).to contain_exactly('rails', 'model')
        end
      end
    RUBY
    in_rspec_app('spec/models/post_spec.rb' => script) { assert_passes(rspec) }
  end
end
