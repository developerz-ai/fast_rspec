# frozen_string_literal: true

require_relative 'support'

# Tests on several workers recording one cassette. Separate Cassette objects see only the file,
# as separate processes would.
class VCRConcurrencyTest < Minitest::Test
  include VCRTestSupport

  def test_once_keeps_the_first_recording
    with_vcr do |dir|
      first, second = Array.new(2) { cassette(:once) }
      eject_with(first, 'http://a.com/first')
      eject_with(second, 'http://a.com/second')

      assert_equal ['http://a.com/first'], recorded_uris(dir, 'x')
    end
  end

  def test_new_episodes_from_all_of_them_are_kept
    with_vcr do |dir|
      urls = Array.new(8) { |n| "http://a.com/#{n}" }
      cassettes = urls.map { cassette(:new_episodes) }
      cassettes.zip(urls).map { |one, url| Thread.new { eject_with(one, url) } }.each(&:join)

      assert_equal urls, recorded_uris(dir, 'x').sort
      assert_equal %w[x.yml], Dir.children(dir)
    end
  end

  def test_one_at_a_time_and_no_lock_is_left
    with_vcr do |dir|
      count = File.join(dir, 'count').tap { |path| File.write(path, 0) }
      threads = Array.new(8) do
        Thread.new do
          25.times do
            VCR::Cassette::Persisters::FileSystem.exclusively('x.yml') do
              number = File.read(count).to_i
              Thread.pass
              File.write(count, number + 1)
            end
          end
        end
      end
      threads.each(&:join)

      assert_equal '200', File.read(count)
      assert_equal %w[count], Dir.children(dir)
    end
  end

  LIB = File.expand_path('../../../lib', __dir__)
  COMMAND = [RbConfig.ruby, "-I#{LIB}/compat", "-I#{LIB}", '-e'].freeze
  LOADED = "require 'vcr'\nVCR::Cassette::Persisters::FileSystem.storage_location = '.'\n"

  # On NFS, say, or without the right to read it. There it is as upstream, which locks nothing.
  def test_a_directory_that_cannot_be_locked
    ['class File; def flock(_how) = raise(Errno::EBADF); end',
     "Dir.mkdir('x')\nFile.chmod(0o300, 'x')"].each do |obstacle|
      code = <<~RUBY
        #{LOADED}
        #{obstacle}
        VCR::Cassette::Persisters::FileSystem.storage_location = File.directory?('x') ? 'x' : '.'
        VCR::Cassette::Persisters::FileSystem.exclusively('x.yml') { puts 'recorded' }
      RUBY
      out = Dir.mktmpdir { |dir| IO.popen([*COMMAND, code, { chdir: dir, err: %i[child out] }], &:read) }

      assert_equal "recorded\n", out
    end
  end

  # A token that the application fetches, say.
  def test_a_hook_that_records_another_cassette
    with_vcr do |dir|
      VCR.configure do |config|
        config.before_record(:needs_token) do
          VCR.use_cassette('token') { |token| token.record_http_interaction(interaction('http://a.com/token')) }
        end
      end
      VCR.use_cassette('page', tag: :needs_token) do |page|
        page.record_http_interaction(interaction('http://a.com/page'))
      end
      recorded = %w[token page].map { |name| recorded_uris(dir, name) }

      assert_equal [['http://a.com/token'], ['http://a.com/page']], recorded
    end
  end

  # Upstream lets them all through, as it knows no lock.
  def test_a_hook_that_waits_for_others_that_record
    { thread: ->(work) { Thread.new(&work).join }, fiber: ->(work) { Fiber.new(&work).resume } }.each do |name, start|
      with_vcr do |dir|
        record = lambda do
          VCR.use_cassette('token') { |token| token.record_http_interaction(interaction('http://a.com/token')) }
        end
        VCR.configure { |config| config.before_record(:needs_token) { start.call(record) } }
        VCR.use_cassette('page', tag: :needs_token) do |page|
          page.record_http_interaction(interaction('http://a.com/page'))
        end

        assert_equal %w[page.yml token.yml], Dir.children(dir).sort, name
      end
    end
  end

  # What a hook does takes time, in which another process may write the cassette.
  def test_what_is_written_while_a_hook_runs_is_kept
    with_vcr do |dir|
      first, second = Array.new(2) { cassette(:new_episodes) }
      others = [second]
      VCR.configure { |config| config.before_record { (other = others.pop) && eject_with(other, 'http://a.com/2') } }
      eject_with(first, 'http://a.com/1')

      assert_equal %w[http://a.com/1 http://a.com/2], recorded_uris(dir, 'x').sort
    end
  end

  def test_persisters_made_from_that_for_files
    file_system = VCR::Cassette::Persisters::FileSystem
    [Module.new { extend file_system }, Class.new { include file_system }.new].each do |persister|
      with_vcr do |dir|
        VCR.cassette_persisters[:own] = persister
        persister.storage_location = dir
        VCR.use_cassette('x', persist_with: :own) do |page|
          page.record_http_interaction(interaction('http://a.com/'))
        end

        assert_equal ['http://a.com/'], recorded_uris(dir, 'x')
      end
    end
  end

  # A server that a test has started, say. It may live longer than the next test waits.
  def test_a_process_that_is_forked_meanwhile_does_not_keep_the_lock
    skip unless Process.respond_to?(:fork)

    with_vcr do |dir|
      child = VCR::Cassette::Persisters::FileSystem.exclusively('x.yml') { Process.fork { sleep } }

      assert File.new(dir).flock(File::LOCK_EX | File::LOCK_NB)
    ensure
      Process.kill('KILL', child) && Process.wait(child)
    end
  end

  # Making a directory fails if it is there.
  ALONE = <<~RUBY.freeze
    #{LOADED}
    $stdout.sync = true
    puts 'loaded'
    gets
    50.times do
      VCR::Cassette::Persisters::FileSystem.exclusively('x.yml') do
        Dir.mkdir('taken')
        sleep 0.001
        Dir.rmdir('taken')
      end
    end
    puts 'done'
  RUBY

  # As in two shells, or a shell and an editor.
  def test_processes_with_other_temporary_directories_wait_for_each_other
    Dir.mktmpdir do |dir|
      others = %w[a b].map do |name|
        env = { 'TMPDIR' => File.join(dir, name).tap { |path| Dir.mkdir(path) } }
        IO.popen([env, *COMMAND, ALONE, { chdir: dir, err: %i[child out] }], 'r+')
      end
      others.each(&:gets)
      others.each(&:puts)

      assert_equal %W[done\n done\n], others.map(&:read)
      others.each(&:close)
    end
  end

  def test_an_isolated_worker_has_cassettes_of_its_own
    with_vcr do
      VCR.use_cassette('main') do
        own = Thread.new { VCR.current_cassette.name }.value
        isolated = Thread.new do
          VCR.isolate_thread!
          before = VCR.current_cassette
          VCR.insert_cassette('worker')
          [before, Thread.new { VCR.current_cassette.name }.value, VCR.eject_cassette.name]
        end.value

        assert_equal 'main', own
        assert_equal [nil, 'worker', 'worker'], isolated
        assert_equal 'main', VCR.current_cassette.name
      end
    end
  end

  def test_a_thread_outliving_its_worker_still_sees_the_workers_cassettes
    with_vcr do
      started = Queue.new
      go = Queue.new
      Thread.new do
        VCR.isolate_thread!
        VCR.insert_cassette('worker')
        started << Thread.new do
          go.pop
          VCR.current_cassette.name
        end
      end.join
      child = started.pop
      Thread.new { VCR.turned_on? }.join # another thread's first access forgets finished ones
      go << true

      assert_equal 'worker', child.value
    end
  end

  def test_a_finished_worker_is_forgotten
    contexts = VCR::Contexts.new
    worker = Thread.new { contexts.isolate! }.tap(&:join)
    Thread.new { contexts.current }.join

    assert_empty contexts.instance_variable_get(:@roots)
    refute_includes contexts.instance_variable_get(:@contexts).keys, worker
  end

  def test_a_hook_working_on_one_worker_does_not_disable_the_others
    hooks = VCR::LibraryHooks.new
    disabled = hooks.exclusively_enabled(:faraday) do
      worker = Thread.new do
        FastRspec::WorkerGroup.enter
        hooks.disabled?(:webmock)
      end
      [hooks.disabled?(:webmock), worker.value]
    end

    assert_equal [true, false], disabled
  end

  private

  # `recording?` reads the file, as the first request would.
  def cassette(mode) = VCR::Cassette.new('x', record: mode).tap(&:recording?).tap(&:http_interactions)

  def eject_with(cassette, url)
    cassette.record_http_interaction(interaction(url))
    cassette.eject
  end
end
