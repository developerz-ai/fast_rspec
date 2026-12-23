# frozen_string_literal: true

require 'bundler'
require 'fileutils'
require 'open3'
require 'shellwords'
require 'tmpdir'

# Upstream's gems beside ours in one bundle, where a gem that sorts after ours needs them or the
# Gemfile names them. Whatever starts the suite loads upstream's first, and it runs on ours all the same.
class StartingOverTest < Minitest::Test
  parallelize_me!

  ROOT = File.expand_path('../../..', __dir__)
  # The Gemfile of each bundle, beside what all have.
  GEMS = {
    'minitest_5' => ["gem 'minitest', '5.27.0', require: false"],
    'minitest_5_reporters' => ["gem 'minitest', '5.27.0', require: false", "gem 'minitest-reporters', '1.8.0'"],
    'minitest_6' => ["gem 'minitest', '6.1.0', require: false"],
    'minitest_6_reporters' => ["gem 'minitest', '6.1.0', require: false", "gem 'minitest-reporters', '1.8.0'"],
    'rspec' => ["gem 'rspec-core', '3.13.7', require: false", "gem 'rspec-its', '2.0.0'"]
  }.freeze

  FILES = {
    'Rakefile' => <<~RUBY,
      require 'minitest/test_task'
      require 'rake/testtask'
      Minitest::TestTask.create(:own)
      Rake::TestTask.new(:rakes) { |t| t.libs << 'test'; t.options = '-v'; t.pattern = 'test/*_test.rb' }
      Rake::TestTask.new(:direct) { |t| t.loader = :direct; t.libs << '.' << 'test'; t.pattern = 'test/*_test.rb' }
      if Rake.application.top_level_tasks == %w[spec]
        require 'rspec/core/rake_task'
        RSpec::Core::RakeTask.new(:spec) { |t| t.ruby_opts = '-w -Isupport' }
      end
    RUBY
    'test/test_helper.rb' => <<~RUBY,
      require 'fast_rspec'
      require 'minitest/autorun'
      Bundler.require
      Minitest::Reporters.use!(Minitest::Reporters::DefaultReporter.new) if defined?(Minitest::Reporters)
    RUBY
    'test/early_test.rb' => <<~RUBY,
      require 'minitest/autorun'
      require 'test_helper'

      class EarlyTest < Minitest::Test
        def test_version = assert_equal(Gem.loaded_specs['minitest'].version.to_s, Minitest::VERSION)
        def test_origin = assert_includes(Minitest.method(:run).source_location.first, '/lib/fast_rspec/')
      end
    RUBY
    'spec/spec_helper.rb' => "require 'fast_rspec'\n",
    'spec/early_spec.rb' => <<~RUBY,
      require 'rspec/autorun'
      require 'spec_helper'
      require 'late'

      RSpec.describe('early') do
        it('is ours') { expect(RSpec::Core::Runner.method(:run).source_location.first).to include('/lib/fast_rspec/') }
        it('warns') { expect($VERBOSE).to be true }
      end
    RUBY
    'support/late.rb' => '',
    # It takes a slot that no other run may have, say, and gives it back at the end.
    'bin/rspec' => <<~RUBY
      require 'bundler/setup'
      slot = File.open('slot', 'w')
      slot.flock(File::LOCK_EX)
      at_exit { File.write('given_back', '') }
      load Gem.bin_path('rspec-core', 'rspec')
    RUBY
  }.freeze

  { 'rake own' => 2, "rake own A='-v -n \"/a b|origin/\"'" => 1, 'rake rakes' => 2, 'rake direct' => 2,
    'ruby -Itest test/early_test.rb -n /origin/' => 1, 'm test/early_test.rb:5' => 1, 'm test' => 2,
    'minitest test/early_test.rb' => 2, '%<minitest>s/minitest -Itest test/early_test.rb' => 2,
    "ruby -Itest -e 'require \"minitest/autorun\"; ARGV.each { |file| load(file) }' test/early_test.rb" => 2 }
    .each do |command, tests|
    GEMS.keys.grep(/minitest/).each do |bundle|
      next if command.include?('/minitest') && bundle.include?('5') # which has no command of its own

      define_method("test_#{command}_with_#{bundle}") do
        out, status = run_in_project(bundle, format(command, minitest: executables(bundle, 'minitest')))

        assert_predicate status, :success?, out
        assert_match(/^\e?\S*#{tests} (?:runs|tests), .*\b0 failures, 0 errors/, out)
      end
    end
  end

  ['%<rspec>s/rspec', 'rake spec', 'ruby spec/early_spec.rb'].each do |command|
    define_method("test_#{command}_with_rspec_core") do
      command = format(command, rspec: executables('rspec', 'rspec-core'))
      command = command.sub('ruby ', '').prepend('ruby -w -Ispec -Isupport ') unless command.start_with?('rake')
      out, status = run_in_project('rspec', command)

      assert_predicate status, :success?, out
      assert_includes out, "\n2 examples, 0 failures\n"
    end
  end

  # Ruby looks for the program in PATH, and only its name is on the command line.
  def test_a_program_that_ruby_has_looked_for
    path = "PATH=#{executables('rspec', 'rspec-core')}:#{ENV.fetch('PATH')}"
    out, status = run_in_project('rspec', "env #{path} ruby -w -Ispec -Isupport -S rspec spec/early_spec.rb")

    assert_predicate status, :success?, out
    assert_includes out, "\n2 examples, 0 failures\n"
  end

  { 'the root' => 'ruby bin/rspec spec/slot_spec.rb',
    'a directory' => 'sh -c "cd spec && ruby ../bin/rspec slot_spec.rb"',
    'PATH' => 'sh -c "chmod +x bin/rspec && PATH=bin:$PATH ruby -S rspec spec/slot_spec.rb"' }
    .each do |place, command|
    define_method("test_what_a_program_of_the_project_sets_up_is_there_from_#{place}") do
      spec = <<~RUBY
        require_relative 'spec_helper'
        RSpec.describe('slot') do
          it('is ours') { expect(RSpec::Core::Runner.method(:run).source_location.first).to include('/lib/fast_rspec/') }
          it('is taken') { expect(File.open('slot').flock(File::LOCK_EX | File::LOCK_NB)).to be false }
        end
      RUBY
      out, _status, left = run_in_project('rspec', command, 'spec/slot_spec.rb' => spec) do |dir|
        Dir["#{dir}/{,spec/}given_back"].size
      end

      assert_includes out, "\n2 examples, 0 failures\n"
      assert_equal 1, left
    end
  end

  private

  def run_in_project(bundle, command, more = {})
    Dir.mktmpdir do |dir|
      { **FILES, **more }.each do |name, content|
        FileUtils.mkdir_p(File.dirname("#{dir}/#{name}"))
        File.write("#{dir}/#{name}", content)
      end
      result = bundler(bundle, 'exec', *command.shellsplit, chdir: dir)
      block_given? ? [*result, yield(dir)] : result
    end
  end

  # Where the commands of a gem are, whatever `bundle exec` finds under their names.
  def executables(bundle, gem)
    out, = bundler(bundle, 'show', gem)
    path = out.lines.last.chomp
    Dir.exist?("#{path}/exe") ? "#{path}/exe" : "#{path}/bin"
  end

  def bundler(name, *command, chdir: ROOT)
    env = Bundler.unbundled_env.merge('BUNDLE_GEMFILE' => gemfile(name), 'BUNDLE_PATH' => ENV.fetch('BUNDLE_PATH'),
                                      'FAST_RSPEC_WORKERS' => nil, 'SEED' => nil)
    Open3.capture2e(env, 'bundle', *command, unsetenv_others: true, chdir: chdir)
  end

  LOCK = Mutex.new
  private_constant :LOCK

  # Kept, with its lockfile, for the next run.
  def gemfile(name)
    path = "#{ROOT}/tmp/command_line_integration/starting_over/#{name}/Gemfile"
    LOCK.synchronize do
      FileUtils.mkdir_p(File.dirname(path))
      File.open("#{path}.busy", 'w') do |file|
        file.flock(File::LOCK_EX) # tests run in several processes
        install(path, GEMS.fetch(name)) unless File.exist?("#{path}.lock")
      end
    end
    path
  end

  def install(path, gems)
    common = ["gem 'fast_rspec', path: '#{ROOT}'", "gem 'rake', '13.4.2'", "gem 'm', '1.7.0', require: false"]
    File.write(path, "source 'https://rubygems.org'\n#{[*common, *gems].join("\n")}\n")
    env = Bundler.unbundled_env.merge('BUNDLE_GEMFILE' => path, 'BUNDLE_PATH' => ENV.fetch('BUNDLE_PATH'))
    out, status = Open3.capture2e(env, 'bundle', 'install', unsetenv_others: true)
    raise out unless status.success?
  end
end
