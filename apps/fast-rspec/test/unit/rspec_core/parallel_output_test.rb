# frozen_string_literal: true

require 'test_helper'
require_relative 'support/command'
require_relative 'support/pools'

# What becomes of the output of examples that run in parallel.
class RSpecCoreParallelOutputTest < Minitest::Test
  include RSpecCore::Command
  include RSpecCore::Pools

  # Output of other programs is attributed by redirecting the file descriptor.
  def test_output_appears_where_a_serial_run_prints_it
    spec = groups(%{it(%q(a)) { sleep(0.1 * (3 - i)); $stdout.puts "out\#{i}"; $stderr.puts "err\#{i}" }})
    each_pool(spec) do |result|
      assert_equal %w[out0 out1 out2 out3], result.out.scan(/out\d/)
      assert_equal %w[err0 err1 err2 err3], result.err.scan(/err\d/)
    end
  end

  # The bytes are those of a file that an example has read.
  def test_an_example_with_a_long_name_that_passed_alone_is_named_with_its_message_whatever_the_encoding
    spec = <<~RUBY
      first = -> { Dir.mkdir('first') && true rescue false }
      RSpec.describe('Größe ' * 40) { it('a') { raise "k\\xFFaputt".b if first.call } }
      RSpec.describe('b') { it('b') {} }
    RUBY
    each_pool(spec, clashes: true) do |result|
      assert_equal 0, result.status, result.err
      assert_includes result.out, "#{'Größe ' * 40}a: RuntimeError: k\uFFFDaputt\n"
    end
  end

  # tty-screen asks for the size of the terminal this way, for one.
  def test_examples_can_use_the_output_as_a_stream
    each_pool(groups(<<~RUBY), own_process: true) do |result|
      it('a') do
        expect { $stderr.ioctl(0, 0) }.to raise_error { |error| expect(error).not_to be_a NoMethodError }
        expect($stdout.fileno).to be_an Integer
        expect(IO.select(nil, [$stdout], nil, 0)).to be_an Array
        expect { $stdout.read }.to raise_error(IOError)
        system('echo', "from \#{i}", out: $stdout)
      end
    RUBY
      assert_includes result.out, '4 examples, 0 failures'
      assert_equal 4, result.out.scan(/from \d/).size
    end
  end

  # It keeps its settings, too: without `sync` nothing would come from a child that leaves by `exit!`.
  def test_the_output_is_the_object_that_a_helper_has_changed
    skip unless Process.respond_to?(:fork)

    with_specs('spec_helper.rb' => <<~RUBY, 'a_spec.rb' => "require './spec_helper'\n#{groups(<<~EXAMPLE)}") do |dir|
      def $stdout.winsize = [24, 100]
      $stdout.sync = true
    RUBY
      it('a') { Process.wait(fork { puts "wide: \#{$stdout.winsize.last}"; exit!(true) }) }
    EXAMPLE
      result = rspec(dir, 'a_spec.rb', env: { 'FAST_RSPEC_WORKERS' => '2' })

      assert_includes result.out, '4 examples, 0 failures'
      assert_equal 4, result.out.scan('wide: 100').size
    end
  end

  def test_the_output_can_be_a_string
    spec = groups("it('a') { puts 'kept'; expect($stdout.string).to include 'kept' }")

    each_pool("$stdout = StringIO.new\n#{spec}") do |result|
      assert_includes result.out, '4 examples, 0 failures'
    end
  end

  # What a worker prints is kept in files that have no name, or one that is killed would leave them.
  def test_a_worker_that_is_killed_while_it_starts_leaves_no_file
    skip unless Process.respond_to?(:fork)

    spec = <<~RUBY
      IO.prepend(Module.new do
        def reopen(*) = File.exist?('died') ? super : File.write('died', '') && Process.kill('KILL', Process.pid)
      end)
      2.times { |i| RSpec.describe(i.to_s) { it('a') { sleep 0.1 } } }
    RUBY
    with_specs('a_spec.rb' => spec) do |dir|
      Dir.mkdir(tmp = File.join(dir, 'files')) # `tmp` would hold what the run has to report
      rspec(dir, 'a_spec.rb', env: { 'TMPDIR' => tmp, 'FAST_RSPEC_WORKERS' => '2' }, clashes: true)

      assert_path_exists File.join(dir, 'died')
      assert_empty Dir.children(tmp)
    end
  end

  def test_a_worker_that_is_killed_as_soon_as_it_has_the_file_leaves_none
    skip 'every file has a name here' unless File.const_defined?(:TMPFILE) && Process.respond_to?(:fork)

    dying = 'Module.new { def unlink(*) = Process.kill(:KILL, Process.pid) }'
    with_specs('a_spec.rb' => "File.singleton_class.prepend(#{dying})\n#{groups("it('a') { puts 'kept' }")}") do |dir|
      Dir.mkdir(tmp = File.join(dir, 'files')) # `tmp` would hold the log of runtimes too
      result = rspec(dir, 'a_spec.rb', env: { 'TMPDIR' => tmp, 'FAST_RSPEC_WORKERS' => '2' })

      assert_equal 4, result.out.scan('kept').size, result.err
      assert_empty Dir.children(tmp)
    end
  end

  def test_file_systems_without_nameless_files_will_do
    without = 'Module.new { def new(path, *, **) = File.directory?(path) ? raise(Errno::EOPNOTSUPP) : super }'

    each_pool("File.singleton_class.prepend(#{without})\n#{groups("it('a') { puts 'kept' }")}") do |result|
      assert_equal 4, result.out.scan('kept').size, result.err
    end
  end
end
