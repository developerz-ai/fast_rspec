# frozen_string_literal: true

require 'test_helper'
require 'fast_rspec/runner/report'
require 'stringio'
require 'tmpdir'

class ReportGithubTest < Minitest::Test
  CLASH = { name: 'b_spec.rb', file: 'b_spec.rb', beside: 1, apart: 0, failure: 'B *is*: `no`', cause: 'port',
            runs_apart: 3, run: 'fast_rspec b_spec.rb' }.freeze

  def suite(failed: [], clashes: [], limits: [])
    { framework: 'rspec', failures: failed.size, failed: failed, clashes: clashes,
      next_run: { workers: 4, seconds: 10.0, start: 0.0, limits: limits } }
  end

  def failure(number)
    { name: "Test #{number}", file: "spec/#{number}_spec.rb", line: number, message: 'no', run: "run #{number}" }
  end

  # The exit code, what the step prints, and the summary.
  def github(*suites, root: '/repo', hint: nil, **env)
    Dir.mktmpdir do |dir|
      path = File.join(dir, 'summary')
      out = StringIO.new
      env = { 'GITHUB_STEP_SUMMARY' => path, 'GITHUB_WORKSPACE' => '/repo' }.merge(env.transform_keys(&:to_s))
      status = FastRspec::Runner::Report::Github.new(suites, root: root, out: out, env: env).write(hint)
      [status, out.string, File.file?(path) ? File.read(path) : nil]
    end
  end

  # Else a message could end the command, or give the runner another one.
  def test_an_annotation_is_one_line_whatever_the_message
    test = { name: 'A, b: c', file: 'spec/a_spec.rb', line: 3, message: "100%\r\n::set-env name=x::y", run: 'x' }
    _, printed, = github(suite(failed: [test]), root: '/repo/engine')

    assert_equal "::error file=engine/spec/a_spec.rb,line=3,title=A%2C b%3A c::100%25%0D%0A::set-env name=x::y\n",
                 printed
  end

  def test_no_more_annotations_than_github_shows
    _, printed, = github(suite(failed: Array.new(15) { |n| failure(n) }, clashes: [CLASH] * 12))

    assert_equal [10, 10], [printed.scan('::error').size, printed.scan('::warning').size]
  end

  def test_the_summary_names_what_failed_and_how_to_repeat_it
    message = "```\nnot a fence"
    _, _, summary = github(suite(failed: [failure(1).merge(message: message), failure(2)]))

    assert_includes summary, "### RSpec: 2 failures\n\n````text\nspec/1_spec.rb:1  Test 1\n```\nnot a fence\n````\n"
    assert_includes summary, "```sh\nrun 1\nrun 2\n```"
  end

  def test_what_passed_only_alone_and_what_holds_up_the_run
    limit = { kind: 'test', name: 'a_spec.rb[1:2]', file: 'a_spec.rb', tests: 1, seconds: 9.0, saves: 6.0 }
    _, _, summary = github(suite(clashes: [CLASH], limits: [limit, { kind: 'work', workers: 8, saves: 5.0 }]))

    assert_includes summary, '- b\_spec.rb, once: B \*is\*: \`no\`. Give it a port of its own'
    assert_match(/^- a\\_spec\.rb\\\[1:2\\\], a single test, takes 9\.0 s of these 10 s .* about 4\.0 s\.$/, summary)
  end

  def test_a_run_with_nothing_to_say_writes_nothing
    assert_equal [0, '', nil], github(suite(limits: [{ kind: 'work', workers: 8, saves: 5.0 }]), hint: 'a hint')
    assert_match(/\n\na hint\n\n\z/, github(suite(clashes: [CLASH]), hint: 'a hint').last)
  end

  def test_somewhere_else_it_says_what_it_is_for
    _, said = capture_io { assert_equal 1, github(suite, GITHUB_STEP_SUMMARY: '').first }

    assert_includes said, 'GITHUB_STEP_SUMMARY'
  end
end
