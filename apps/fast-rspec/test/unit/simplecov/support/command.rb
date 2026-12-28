# frozen_string_literal: true

require 'json'
require 'stringio'
require 'tmpdir'
require 'fast_rspec/batteries/simplecov/cli'

# Runs the `simplecov` command. What the tests expect of it is what that of simplecov 1.4.0 prints.
module CoverageCommand
  Answer = Struct.new(:status, :out, :err)

  # Yields the path of a report on these files, whose lines are given as how often each one ran.
  def with_report(files = {}, document = {})
    coverage = files.transform_values { |entry| entry.is_a?(Array) ? entry_of(entry) : entry }
    Dir.mktmpdir do |dir|
      path = File.join(File.realpath(dir), 'coverage.json')
      File.write(path, JSON.generate(coverage: coverage, **document))
      yield path
    end
  end

  def entry_of(lines, **more)
    relevant = lines.compact
    covered = relevant.count(&:positive?)
    { lines: lines, total_lines: relevant.size, covered_lines: covered,
      lines_covered_percent: relevant.empty? ? 100.0 : covered * 100.0 / relevant.size, **more }
  end

  def simplecov(*arguments)
    out = StringIO.new
    err = StringIO.new
    status = SimpleCov::CLI.run(arguments, stdout: out, stderr: err)
    Answer.new(status, out.string, err.string)
  end

  # A text whose lines may begin with spaces, behind a bar.
  def barred(text) = text.gsub(/^\|/, '')

  def assert_answer(out, *)
    assert_equal Answer.new(0, out, ''), simplecov(*)
  end

  # Nothing but one line on stderr, and exit code 1.
  def assert_refused(line, *)
    assert_equal Answer.new(1, '', "#{line}\n"), simplecov(*)
  end
end
