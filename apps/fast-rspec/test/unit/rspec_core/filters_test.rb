# frozen_string_literal: true

require 'test_helper'
require_relative 'support/command'

class RSpecCoreFiltersTest < Minitest::Test
  include RSpecCore::Command

  LIB = File.join(ROOT, 'lib')

  # Upstream keeps a nil-valued default the other side has no rule for.
  def test_exclusion_of_a_nil_value
    result = run_spec(<<~RUBY, '-fd')
      RSpec.configure { |c| c.filter_run_excluding(quarantined: nil) }
      RSpec.describe('g') do
        it('tagged nil', quarantined: nil) {}
        it('tagged true', quarantined: true) {}
        it('untagged') {}
      end
    RUBY

    assert_includes result.out, "g\n  tagged true\n  untagged\n"
  end

  # Every group asks for the selection; it is rebuilt only when the rules change, not hashed
  # again each time.
  def test_file_selection_is_built_once_per_change_of_the_rules
    out, = Open3.capture2e(RbConfig.ruby, '-I', File.join(LIB, 'compat'), '-I', LIB, '-e', <<~RUBY)
      require 'rspec/core'
      HASHED = []
      id = Class.new { def hash = (HASHED << 1; super) }.new
      manager = RSpec::Core::FilterManager.new
      manager.add_ids('a_spec.rb', [id])
      first = manager.inclusions.file_selection
      before = HASHED.size
      100.times { manager.inclusions.file_selection }
      manager.add_ids('b_spec.rb', ['1'])
      puts [HASHED.size - before, first.equal?(manager.inclusions.file_selection)].inspect
    RUBY

    assert_equal "[0, false]\n", out
  end

  # Upstream's webmock is a gem like any other, and its frames are shown. So are those of the
  # standard library where it is not in a directory called `ruby`, as in TruffleRuby.
  def test_the_batteries_are_not_in_backtraces
    out = run_spec(<<~RUBY, own_process: true).out # or the frames of this test are in the backtrace
      require 'webmock/rspec'
      RSpec.describe('g') { it('a') { Net::HTTP.get(URI('http://a.test/')) } }
    RUBY

    assert_includes out, 'Real HTTP connections are disabled'
    frames = out.scan(/^ +# (\S+:\d+):in/).flatten

    assert_equal(['./a_spec.rb:2'], frames.reject { |frame| frame.start_with?(RbConfig::CONFIG['rubylibdir']) })
  end

  # As ci-queue and many a spec_helper do it, by the paths of upstream's gems.
  def test_patterns_of_a_project_find_rspecs_own_files
    ['/gems/rspec-', 'lib/rspec/(core|expectations|matchers|mocks|support)'].each do |pattern|
      out = run_spec(<<~RUBY).out
        RSpec.configure { |config| config.backtrace_exclusion_patterns = [%r{#{pattern}}, %r{exe/|/bin/|ruby/}] }
        RSpec.describe('g') { it('a') { expect(1).to eq(2) } }
      RUBY

      assert_equal ['./a_spec.rb:2'], out.scan(/^ +# (\S+:\d+):in/).flatten
    end
  end

  # Only this gem's own lib/compat is hidden, not a project's.
  def test_a_projects_lib_compat_stays_in_backtraces
    spec = "require_relative 'lib/compat/parser'\nRSpec.describe('g') { it('e') { parse } }\n"
    result = with_specs('lib/compat/parser.rb' => "def parse = raise('broken')\n", 'a_spec.rb' => spec) do |dir|
      rspec(dir, 'a_spec.rb')
    end

    assert_includes result.out, '# ./lib/compat/parser.rb:1'
  end
end
