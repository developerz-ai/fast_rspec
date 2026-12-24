# frozen_string_literal: true

require 'test_helper'
require_relative 'support/command'

# Which files must not run beside others when workers are threads, by what is written in them.
class RSpecCoreProcessWideTest < Minitest::Test
  include RSpecCore::Command

  # Each waits for the other. All that is compared here would be a change to the process if it were
  # followed by something else.
  def test_files_that_only_compare_constants_run_at_the_same_time
    files = { '1' => '2', '2' => '1' }.to_h do |own, other|
      ["#{own}_spec.rb", <<~RUBY]
        RSpec.describe(Array) do
          it('meets the other') do
            File.write('#{own}', '')
            500.times { File.exist?('#{other}') ? break : sleep(0.01) }
            expect(File.exist?('#{other}')).to be true
            expect(described_class.new).to eq []
            expect(ENV['NONE'] == 'x' || $stdout == 1 || ENV['NONE'] =~ /x/).to be_falsy
            expect({ ENV['NONE'] => 1 }).to eq(nil => 1)
            expect(Array.name == 'x' || Struct.new(:a).new.a = 1).to eq 1
            expect(Struct.new(:a).new([]).a[0] = Comparable.instance_methods.size >= 1).to be true
            Class.new.class_eval { $VERBOSE = nil }
          end
        end
      RUBY
    end
    env = { 'FAST_RSPEC_WORKERS' => '2', 'FAST_RSPEC_POOL' => 'thread' }

    with_specs(files) { |dir| assert_includes rspec(dir, *files.keys, env: env).out, '2 examples, 0 failures' }
  end

  def test_what_changes_the_whole_process_is_recognized
    result = run_spec(<<~'RUBY')
      require 'fast_rspec/rspec/core/parallel/driver'
      changes = [
        'expect(Clock).to receive(:now)', 'expect(::Clock.main).not_to(receive(:now))', 'expect(Clock).to have_received(:now)',
        "expect(described_class)\n  .to receive_messages(now: 1)", "expect(\n  Clock\n).to_not receive(:now)",
        'allow(Clock).to receive(:now)', 'Clock.zone = :utc', '::App::Clock.config.zone ||= 1', "ENV['TZ'] = 'UTC'", "ENV['TZ'] ||= 'UTC'", '$stdout = StringIO.new',
        '$stdout.reopen(file)', "STDERR.reopen '/dev/null', 'w'", "ENV.merge!('TZ' => 'UTC')", 'ENV.clear', "ENV.delete('TZ')",
        'Clock.configure { |config| config.zone = :utc }', 'Clock.config[:zone] = :utc', "Clock.config['a'].zone ||= 1", 'ZONES[:utc] = 0',
        'Clock.ticks += 1', 'described_class.instance_variable_set(:@zone, nil)', 'Object.send(:remove_const, :Clock)',
        'Clock.class_eval { def now = 1 }', '$clock = Clock.new', 'FileUtils.cd(dir) { }', 'File.umask(0)'
      ]
      RSpec.describe('changes') do
        it('are') { expect(changes.grep_v(RSpec::Core::Parallel::Driver::PROCESS_WIDE)).to eq [] }
      end
    RUBY

    assert_includes result.out, '1 example, 0 failures'
  end
end
