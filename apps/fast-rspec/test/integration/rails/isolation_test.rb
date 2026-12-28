# frozen_string_literal: true

require_relative 'helper'

# What a Rails app keeps outside of its databases.
class RailsIsolationTest < Minitest::Test
  include RailsAppHelper

  # Three classes with the same test, for a worker each.
  def three_times(body)
    <<~RUBY
      require 'test_helper'

      %w[One Two Three].each do |name|
        Object.const_set("\#{name}Test", Class.new(ActiveSupport::TestCase) do
          test('it') do
      #{body.gsub(/^/, ' ' * 6)}
          end
        end)
      end
    RUBY
  end

  def with_helper(code, test, env: {})
    in_app('test/models/three_test.rb' => three_times(test)) do
      write('test/test_helper.rb', "#{read('test/test_helper.rb')}\n#{code}\n" \
                                   "ActiveSupport::TestCase.parallelize(workers: 3, threshold: 0)\n")
      yield(rails('test', env: env))
    end
  end

  # Rails.cache is a directory in an app that does not say otherwise.
  def test_file_caches
    with_helper("Rails.cache.write('early', 1)", <<~RUBY) do |outcome|
      assert_equal 1, $early ||= Rails.cache.read('early')
      Rails.cache.write('page', name + self.class.name)
      sleep 0.3
      assert_equal name + self.class.name, Rails.cache.read('page')
      Rails.cache.clear
      sleep 0.3
      Rails.cache.write('page', 'new')
      sleep 0.3
      assert_equal 'new', Rails.cache.read('page')
    RUBY
      assert_passes(outcome)
      assert_empty(Dir["#{@app}/tmp/cache/fast_rspec*"])
      refute_empty(Dir["#{@app}/tmp/cache/**/early"])
    end
  end

  # Files that rows in the template belong to were there before the workers.
  def test_files_stored_before_there_are_workers
    with_storage_workers(<<~SEED, <<~RUBY) do
      require 'minitest/mock'
      ActiveStorage::Blob.service.upload('early', StringIO.new('seed'))
    SEED
      service.upload('own', StringIO.new(self.class.name))
      sleep 0.3
      assert_equal ['seed', self.class.name], [service.download('early'), service.download('own')]
      FileUtils.rm_rf(service.root)
      sleep 0.3
      File.stub(:exist?, true) { assert_equal 'seed', service.download('early') }
    RUBY
      assert_equal 'seed', read('tmp/storage/ea/rl/early')
    end
  end

  # As some suites do when they are done, which other workers are not.
  def test_whoever_empties_the_storage_leaves_the_files_of_other_workers
    with_storage_workers("FileUtils.mkdir_p('tmp/storage')", <<~RUBY) { nil }
      service.upload('own', StringIO.new('mine'))
      sleep 0.3
      FileUtils.rm_rf(Dir['tmp/storage/*'])
      sleep 0.3
      assert_equal 'mine', service.download('own')
    RUBY
  end

  # What a test does to them is over with the test, or at least with the run: the rows stay.
  def test_files_stored_before_there_are_workers_and_then_purged
    seeds = <<~RUBY
      service = ActiveStorage::Blob.service
      service.root = Pathname(service.root)
      %w[purged replaced variants/early/small variants/earlier/small].each { |key| service.upload(key, StringIO.new('seed')) }
    RUBY
    with_storage_workers(seeds, <<~RUBY) do
      assert_equal %w[seed seed], [service.download('purged'), service.download('replaced')]
      sleep 0.3
      service.delete('purged')
      service.upload('replaced', StringIO.new(self.class.name))
      service.delete_prefixed('variants/early/')
      sleep 0.3
      there = %w[purged replaced variants/early/small variants/earlier/small].map { |key| service.exist?(key) }
      assert_equal [false, true, false, true], there
      assert_equal self.class.name, service.download('replaced')
    RUBY
      assert_equal(['seed'] * 4, Dir["#{@app}/tmp/storage/{pu,re,va}/**/{purged,replaced,small}"].map { File.read(_1) })
    end
  end

  # A browser test has its server in a thread. One of the two has copied the file and is about to put it
  # in place, when the other changes it.
  def test_a_file_that_two_threads_ask_for_first
    seed = <<~RUBY
      require 'active_storage/service/disk_service'
      disk = ActiveStorage::Service::DiskService.new(root: 'tmp/storage')
      %w[early untouched].each { |key| disk.upload(key, StringIO.new('seed')) }
    RUBY
    with_storage_workers(seed, <<~RUBY) do
      FileUtils.rm_rf(service.root)
      assert_equal 'seed', service.download('untouched')
      slowly = Module.new { def cp(...) = super.tap { sleep 0.5 if Thread.current[:slow] } }
      FileUtils.singleton_class.prepend(slowly)
      other = Thread.new { Thread.current[:slow] = true; service.send(:path_for, 'early') }
      sleep 0.2
      service.upload('early', StringIO.new('changed'))
      other.join
      assert_equal 'changed', service.download('early')
    RUBY
      assert_equal 'seed', read('tmp/storage/ea/rl/early')
    end
  end

  def test_application_parallelize_setup_owns_storage
    setup = <<~'RUBY'
      ActiveSupport::TestCase.parallelize_setup do |worker|
        ActiveStorage::Blob.service.root = "tmp/custom-storage-#{worker}"
      end
    RUBY
    with_helper(setup, <<~'RUBY') { |outcome| assert_passes(outcome) }
      service = ActiveStorage::Blob.service
      refute FastRspec::Isolation::Storage.active?
      assert_equal "tmp/custom-storage-#{FastRspec::Runner.worker_id}", service.root.to_s
      service.upload('own', StringIO.new(self.class.name))
      assert_equal self.class.name, service.download('own')
    RUBY
  end

  def test_storage_opt_out_leaves_the_rails_default
    setup = <<~RUBY
      FastRspec.configure { |config| config.disable(:storage) }
      STORAGE_ROOT = ActiveStorage::Blob.service.root
    RUBY
    with_helper(setup, <<~'RUBY', env: { 'FAST_RSPEC_WORKERS' => '3' }) { |outcome| assert_passes(outcome) }
      service = ActiveStorage::Blob.service
      refute FastRspec::Isolation::Storage.active?
      worker = FastRspec::Runner.worker_id
      refute_nil worker
      expected = defined?(ActiveStorage::TestDiskServices) ? File.join(STORAGE_ROOT, "worker-#{worker}") : STORAGE_ROOT
      assert_equal expected, service.root.to_s
      service.upload(self.class.name, StringIO.new('native'))
      assert_equal 'native', service.download(self.class.name)
    RUBY
  end

  # Keep each worker occupied until all three have taken a test, regardless of startup timing.
  def with_storage_workers(setup, test)
    record_root = <<~'RUBY'
      service = ActiveStorage::Blob.service
      File.write("tmp/storage-worker-#{Process.pid}", File.expand_path(service.root))
      Timeout.timeout(15) { sleep 0.01 until Dir['tmp/storage-worker-*'].size >= 3 }
    RUBY
    with_helper("require 'timeout'\n#{setup}", record_root + test, env: { 'FAST_RSPEC_WORKERS' => '3' }) do |outcome|
      assert_passes(outcome)
      roots = Dir["#{@app}/tmp/storage-worker-*"].map { File.read(_1) }

      assert_storage_roots(roots)
      yield
    end
  end

  def assert_storage_roots(roots)
    storage = File.realpath("#{@app}/tmp/storage")
    worker_names = roots.map do |root|
      assert_equal File.dirname(storage), File.realpath(File.dirname(root))
      refute_path_exists(root)
      File.basename(root)
    end

    assert_equal(%w[0 1 2], worker_names.sort.map { |name| name[/\Astorage-fast_rspec-[0-9a-f]+-w([0-2])\z/, 1] })
    assert_empty(Dir["#{storage}{-fast_rspec-*,/worker-*}"])
  end

  def test_files_of_a_worker_that_is_killed
    with_helper('', <<~RUBY) do |outcome|
      ActiveStorage::Blob.service.upload('own', StringIO.new(name))
      FileUtils.touch('tmp/killed')
      Process.kill('KILL', Process.pid)
    RUBY
      assert_path_exists("#{@app}/tmp/killed", outcome.output)
      assert_empty(Dir["#{@app}/tmp/storage-fast_rspec*"])
    end
  end

  # Rails' workers have a schema and no rows; a suite it runs in one process has what is there.
  def test_rows_somebody_left_in_the_test_database
    { 'workers: 3, threshold: 0' => 0, 'workers: 1' => 1 }.each do |options, rows|
      in_app('test/models/three_test.rb' => three_times("assert_equal #{rows}, Post.where(title: 'left').count")) do
        named = read('config/database.yml').sub('.sqlite3', "<%= ENV['TEST_ENV_NUMBER'] %>.sqlite3")
        write('config/database.yml', named)
        write('test/test_helper.rb', "#{read('test/test_helper.rb')}\nPost.create!(title: 'left')\n" \
                                     "ActiveSupport::TestCase.parallelize(#{options})\n")

        assert_passes(rails('test', env: { 'FAST_RSPEC_WORKERS' => (rows.zero? ? nil : '3') }))
      end
    end
  end

  def test_the_port_of_the_server_among_the_exceptions_of_webmock
    with_helper(<<~HELPER, <<~RUBY) { |outcome| assert_passes(outcome) }
      require 'capybara/rails'
      require 'webmock/minitest'
      Capybara.server_port = 9910
      WebMock.disable_net_connect!(allow: ['127.0.0.1:9910', /example/])
    HELPER
      Capybara::Server.new(->(_env) { [200, {}, ['here']] }).boot
      sleep 0.3
      assert_equal 'here', Net::HTTP.get(URI("http://127.0.0.1:\#{Capybara.server_port}/"))
      assert_raises(WebMock::NetConnectNotAllowedError) { Net::HTTP.get(URI('http://127.0.0.1:9000/')) }
    RUBY
  end

  # A database that a subprocess makes again is still the worker's, which tells it by the environment.
  def test_a_subprocess_that_prepares_the_database
    in_app('test/models/three_test.rb' => three_times(<<~RUBY)) do
      assert_equal true, system('bin/rails', 'db:test:prepare')
      Post.connection.reconnect!
      Post.create!(title: name)
      assert_equal 1, Post.count
    RUBY
      write('test/test_helper.rb', "#{read('test/test_helper.rb')}\n" \
                                   "ActiveSupport::TestCase.parallelize(workers: 3, threshold: 0)\n")
      outcome = rails('test', env: { 'DATABASE_URL' => 'sqlite3:storage/test.sqlite3' })

      assert_passes(outcome)
      refute_output(outcome, "had been a worker's copy")
      assert_empty(Dir["#{@app}/storage/test.sqlite3[-_][0-9]*"])
    end
  end
end
