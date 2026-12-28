# frozen_string_literal: true

require 'json'

module PublicSuites
  # What one run of a suite gave: for each test its outcome and messages, in the order in which they were reported.
  class Results
    # What differs between any two runs, whatever they run on.
    VOLATILE = [
      [/0x\h{6,}/, '0x…'],
      [/#<(Double|InstanceDouble|ClassDouble|ObjectDouble)[^>]*>/, '#<\1>'],
      [/\b\d+(\.\d+)? (seconds?|ms|minutes?)\b/, '… \2'],
      [%r{/tmp/[\w./-]+}, '/tmp/…'],
      [/\b(object_id|pid)[ =:]+\d+/, '\1 …']
    ].freeze

    # RSpec's words for Minitest's codes.
    STATUSES = { '.' => 'passed', 'S' => 'pending' }.freeze

    # Minitest has it in the message of an error. The lines of the framework in it are not the same, nor need they be.
    BACKTRACE = /\n {4}\S+:in .*/

    # `root` is the directory of the copy that ran, which messages name.
    def self.of_rspec(path, root:)
      report = JSON.parse(File.read(path))
      tests = report.fetch('examples').map do |example|
        exception = example['exception']
        [example.fetch('id'), example.fetch('status'),
         exception ? exception.values_at('class', 'message').join(': ') : '']
      end
      outside = report.fetch('summary').fetch('errors_outside_of_examples_count', 0)
      new(tests, root: root, outside: outside)
    end

    def self.of_minitest(path, root:)
      tests = File.readlines(path, encoding: 'UTF-8').map do |line|
        name, code, failures = JSON.parse(line)
        [name, STATUSES.fetch(code, 'failed'), failures.join("\n").gsub(BACKTRACE, '')]
      end
      new(tests, root: root)
    end

    attr_reader :names, :outside

    def initialize(tests, root:, outside: 0)
      @outside = outside
      @names = tests.map { |name, *| stable(name, root) } # some have an object in them
      # Some suites have several tests of one name. Then the lot of them has to be the same.
      @by_name = tests.group_by { |name, *| stable(name, root) }.transform_values do |rows|
        rows.map { |_name, status, message| [status, stable(message, root)] }.sort
      end
    end

    def size = names.size

    def failed = @by_name.select { |_name, rows| rows.any? { |status, _message| status == 'failed' } }.keys

    # What is not the same on both, one line each. `known` has patterns for names that depend on more than their code.
    def differences(other, known: [])
      all = (@by_name.keys | other.by_name.keys).reject { |name| known.any? { |pattern| pattern.match?(name) } }
      lines = all.filter_map { |name| difference(name, @by_name[name], other.by_name[name]) }
      return lines if outside == other.outside

      ["errors outside of the tests: #{outside}, then #{other.outside}", *lines]
    end

    protected

    attr_reader :by_name

    private

    def stable(message, root)
      VOLATILE.reduce(message.gsub(root, '.')) { |text, (pattern, replacement)| text.gsub(pattern, replacement) }
    end

    def difference(name, ours, theirs)
      return if ours == theirs
      return "#{name}: #{ours ? 'gone' : 'new'}" unless ours && theirs

      before, after = [ours, theirs].map { |rows| rows.map(&:first).uniq.join('+') }
      return "#{name}: #{before}, then #{after}#{excerpt(theirs)}" unless before == after

      "#{name}: #{before} with another message#{excerpt(ours)}#{excerpt(theirs)}"
    end

    def excerpt(rows)
      text = rows.map(&:last).reject(&:empty?).first.to_s.strip
      text.empty? ? '' : "\n      #{text[0, 300].gsub("\n", "\n      ")}"
    end
  end
end
