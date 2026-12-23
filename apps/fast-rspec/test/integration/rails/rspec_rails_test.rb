# frozen_string_literal: true

require_relative 'helper'

# rspec-rails as an app meets it: installed by its generator, run by `rspec` and by rake.
# rubocop:disable-next Minitest/MultipleAssertions -- booting an app is slow, so each test looks at a run from all sides
class RspecRailsTest < Minitest::Test
  include RailsAppHelper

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
      # rspec-rails takes no part in this one.
      assert_output(rails('generate', 'system_test', 'things'), %r{create\s+test/system/things_test\.rb})
      # `ruby -c` checks only its first file.
      Dir.chdir(@app) { Dir['spec/**/*_spec.rb'] }.each do |path|
        checked = run_command('ruby', '-wc', path)

        assert_passes(checked)
        assert_equal("Syntax OK\n", checked.output, path)
      end
    end
  end

  # Rails resolves a reference by the association's name; rspec-rails leaves it blank.
  def test_model_fixture
    in_rspec_app do
      assert_passes(rails('generate', 'rspec:model', 'comment', 'body:string', 'post:references', '--fixture'))
      fixture = "  body: MyString\n  post: \n"

      assert_equal("# Read about fixtures at https://api.rubyonrails.org/classes/ActiveRecord/FixtureSet.html\n\n" \
                   "one:\n#{fixture}\ntwo:\n#{fixture}", read('spec/fixtures/comments.yml'))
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

  # Whatever Rails calls those of `parallelize`: specs may have the name in SQL, where a dash needs quotes.
  def test_the_names_of_the_workers_databases
    names = <<~RUBY
      2.times do |index|
        RSpec.describe "Database \#{index}" do
          it 'has a plain name' do
            File.write('names.log', "\#{ActiveRecord::Base.connection_db_config.database}\\n", mode: 'a')
            sleep 0.5
          end
        end
      end
    RUBY
    in_rspec_app('spec/lib/names_spec.rb' => spec(names)) do
      assert_passes(rspec(env: { 'FAST_RSPEC_WORKERS' => '2' }))
      names = read('names.log').lines(chomp: true).map { |path| File.basename(path) }

      assert_equal(%w[test.sqlite3_0 test.sqlite3_1], names.sort)
    end
  end

  def test_rails_knows_the_spec_directory
    in_rspec_app('spec/models/post_spec.rb' => "# TODO: write one\n") do
      assert_output(rails('notes'), %r{spec/models/post_spec\.rb:\n.*TODO.*write one})
      assert_output(rails('stats'), /Model specs/)
    end
  end

  # Rails autoloads from there.
  def test_the_directory_of_mail_previews_is_known_where_previews_are_shown
    preview = "class PostPreview < ActionMailer::Preview\nend\n"
    database = "development:\n  adapter: sqlite3\n  database: storage/development.sqlite3\n"

    in_rspec_app('spec/mailers/previews/post_preview.rb' => preview) do
      write('config/database.yml', read('config/database.yml') + database)
      directory = %r{/spec/mailers/previews$}
      command = ['runner', 'puts Rails.autoloaders.main.dirs']

      refute_output(rails(*command), directory)
      assert_output(rails(*command, env: { 'RAILS_ENV' => 'development' }), directory)

      write('config/environments/test.rb', 'Rails.application.configure { config.action_mailer.show_previews = true }')

      assert_output(rails(*command), directory)
    end
  end

  CONTROLLER_SPEC = <<~RUBY
    RSpec.describe PostsController, type: :controller do
      paths = PostsController.view_paths.to_a

      it 'renders an empty template and leaves the class its paths' do
        get :index
        expect(response).to have_http_status(:ok)
        expect(response.body).not_to include('<h1>Posts</h1>')
        expect(PostsController.view_paths.to_a).to eq(paths)
      end

      context 'with views' do
        render_views

        it 'renders the template' do
          get :index
          expect(response.body).to include('<h1>Posts</h1>')
        end
      end
    end
  RUBY

  def test_controller_specs_leave_views_out
    in_rspec_app('spec/controllers/posts_controller_spec.rb' => spec(CONTROLLER_SPEC)) do
      outcome = rspec

      assert_passes(outcome)
      assert_output(outcome, /2 examples, 0 failures/)
      threaded = rspec(env: { 'FAST_RSPEC_POOL' => 'thread', 'FAST_RSPEC_WORKERS' => '2' })

      assert_output(threaded, /2 examples, 0 failures/)
    end
  end

  TRAVEL = <<~RUBY
    RSpec.describe 'Travel' do
      def travel_back(destination) = destination

      it 'travels' do
        travel_to Time.utc(2000)
        expect(travel_back(:home)).to eq(:home)
      end

      it 'is back' do
        expect(Time.now.year).to be > 2000
      end
    end
  RUBY

  def test_time_helpers_undo_travel_past_a_helper_of_the_same_name
    in_rspec_app('spec/lib/travel_spec.rb' => spec(TRAVEL)) do
      outcome = rspec('--order', 'defined')

      assert_passes(outcome)
      assert_output(outcome, /2 examples, 0 failures/)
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
