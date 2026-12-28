# frozen_string_literal: true

require 'test_helper'
require_relative 'rspec_core/support/command'
require_relative 'rspec_core/support/pools'
require_relative 'simplecov/support/project'

# In a container without LANG Ruby takes what it reads for US-ASCII. Its own source files are in UTF-8 all the same,
# as are ours and the reports.
class WithoutUTF8Test < Minitest::Test
  include RSpecCore::Command
  include RSpecCore::Pools
  include CoverageProject

  LOCALE = { 'LC_ALL' => 'C', 'LANG' => 'C' }.freeze
  THREADS = { **LOCALE, 'FAST_RSPEC_WORKERS' => '2', 'FAST_RSPEC_POOL' => 'thread' }.freeze

  def test_examples_run_on_threads
    run = run_spec(<<~RUBY, env: THREADS)
      %w[a b].each { |name| RSpec.describe("Größe \#{name}") { it('heißt „Café“') { expect('ä').to eq 'ä' } } }
    RUBY

    assert_equal 0, run.status, run.err
    assert_includes run.out, '2 examples, 0 failures'
  end

  # Before threads start, the source of the specs is searched for what gets in each other's way.
  def test_a_file_in_another_encoding_runs_on_threads
    spec = "# encoding: iso-8859-1\n#{groups("it('heißt „Café“') { expect('ä'.encoding.to_s).to eq 'ISO-8859-1' }")}"
    run = run_spec(spec.delete('„“').encode('ISO-8859-1'), env: { **THREADS, 'LC_ALL' => 'C.UTF-8' })

    assert_equal 0, run.status, run.err
    assert_includes run.out, '4 examples, 0 failures'
  end

  # The second run reads what the first one wrote.
  def test_the_reports_of_coverage_are_read_again
    in_project('lib/cafe.rb' => "# Größe\ndef cafe = 'Café – 日本'\n") do |run|
      results = Array.new(2) do
        run.call(<<~RUBY, LOCALE)
          require 'simplecov'
          SimpleCov.start { command_name "Gr\\u00f6\\u00dfe"; group "B\\u00fccher", 'lib' }
          require 'cafe'
        RUBY
      end

      results.each { |result| assert_predicate result.status, :success?, result.err }
      assert_includes results.last.report.dup.force_encoding('UTF-8'), 'Café – 日本'
    end
  end
end
