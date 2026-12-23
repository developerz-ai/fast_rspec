# frozen_string_literal: true

# The same generated suites on the installed upstream gems and on this checkout, as a markdown
# table: wall time, CPU time of the whole process tree, and peak memory of its largest process.
#
#   bundle exec rake bench          # BENCH_RUNS=5 samples per cell, the median is reported
#   BENCH_SUITE='1 file' bundle exec rake bench          # only suites with this in their title
#
# On an idle machine only. YJIT is off unless RUBY_YJIT_ENABLE=1 is set; the output says which.
require 'etc'
require 'fileutils'
require 'rbconfig'
require 'tmpdir'

module Bench
  ROOT = File.expand_path('..', __dir__)
  RUNS = Integer(ENV.fetch('BENCH_RUNS', '5'))
  # Child processes must not inherit the bundle `rake` runs in.
  CLEAN = ENV.keys.grep(/\ABUNDLE|\AGEM_|\AFAST_RSPEC/).to_h { |key| [key, nil] }.merge('RUBYOPT' => nil).freeze

  Suite = Struct.new(:title, :files, :examples, :body)
  SUITES = [
    Suite.new('5 trivial examples, 1 file', 1, 5, ''),
    Suite.new('10,000 trivial examples, 1 file', 1, 10_000, ''),
    Suite.new('10,000 trivial examples, 100 files', 100, 100, ''),
    Suite.new('40,000 trivial examples, 2,000 files', 2000, 20, ''),
    Suite.new('64 files, 20 examples of 10 ms CPU', 64, 20, 'burn; ')
  ].select { |suite| suite.title.include?(ENV.fetch('BENCH_SUITE', '')) }.freeze

  BURN = <<~RUBY
    def burn
      deadline = Process.clock_gettime(Process::CLOCK_THREAD_CPUTIME_ID) + 0.01
      nil while Process.clock_gettime(Process::CLOCK_THREAD_CPUTIME_ID) < deadline
    end
  RUBY

  Sample = Struct.new(:wall, :cpu, :megabytes)

  module_function

  def call
    puts RUBY_DESCRIPTION, "#{Etc.nprocessors} cores, median of #{RUNS} runs, #{versions}", ''
    puts '| Suite | Stack | Wall | CPU | Peak memory |', '|---|---|---|---|---|'
    SUITES.each { |suite| frameworks.each { |name, stacks| compare(suite, name, stacks) } }
  end

  def frameworks
    ours = %W[-I#{ROOT}/lib/compat -I#{ROOT}/lib]
    {
      'RSpec' => { 'upstream' => ['-S', 'rspec'], 'fast_rspec, 1 worker' => [*ours, "#{ROOT}/exe/rspec"],
                   'fast_rspec' => [*ours, "#{ROOT}/exe/rspec"] },
      'Minitest' => { 'upstream' => ['-e', LOADER], 'fast_rspec, 1 worker' => [*ours, '-e', LOADER],
                      'fast_rspec' => [*ours, '-e', LOADER] }
    }
  end

  LOADER = "require 'minitest/autorun'; Dir['./test/*_test.rb'].each { |file| require file }"
  private_constant :LOADER

  def versions
    %w[rspec-core minitest].map { |name| "#{name} #{Gem::Specification.find_by_name(name).version}" }.join(', ')
  end

  def compare(suite, framework, stacks)
    Dir.mktmpdir do |dir|
      write(suite, dir)
      stacks.each do |stack, command|
        env = stack.include?('1 worker') ? CLEAN.merge('FAST_RSPEC_WORKERS' => '1') : CLEAN
        run(env, command, dir) # fills the file cache, and our log of how long each file takes
        samples = Array.new(RUNS) { run(env, command, dir) }
        puts row("#{framework}: #{suite.title}", stack, samples)
      end
    end
  end

  def row(title, stack, samples)
    middle = Sample.members.to_h { |name| [name, samples.map(&name).sort[RUNS / 2]] }
    format('| %<title>s | %<stack>s | %<wall>.2f s | %<cpu>.2f s | %<megabytes>d MB |',
           title: title, stack: stack, **middle)
  end

  def write(suite, dir)
    %w[spec test tmp].each { |name| Dir.mkdir("#{dir}/#{name}") }
    suite.files.times do |file|
      numbers = suite.examples.times
      specs = numbers.map { |n| "  it('adds #{n}') { #{suite.body}expect(1 + 1).to eq 2 }\n" }.join
      tests = numbers.map { |n| "  def test_adds_#{n} = (#{suite.body}assert_equal(2, 1 + 1))\n" }.join
      File.write("#{dir}/spec/f#{file}_spec.rb", "#{BURN}RSpec.describe 'file #{file}' do\n#{specs}end\n")
      File.write("#{dir}/test/f#{file}_test.rb", "#{BURN}class F#{file}Test < Minitest::Test\n#{tests}end\n")
    end
  end

  # GNU time reports the whole tree's CPU time, and the largest process' peak memory.
  def run(env, command, dir)
    report = "#{dir}/time"
    done = system(env, '/usr/bin/time', '-o', report, '-f', '%e %U %S %M', RbConfig.ruby, *command,
                  chdir: dir, out: File::NULL, err: File::NULL)
    abort "failed: #{command.join(' ')}" unless done

    wall, user, sys, kilobytes = File.read(report).split.map(&:to_f)
    Sample.new(wall, user + sys, kilobytes / 1024)
  end
end

Bench.call
