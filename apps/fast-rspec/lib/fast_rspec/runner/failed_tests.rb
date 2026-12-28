# frozen_string_literal: true

module FastRspec
  module Runner
    # The tests that the last run of a framework's suite has reported as failed, for `fast_rspec report`. The runtime
    # log only knows which groups had a failure, and nothing of a run with a single worker. A run without failures
    # leaves no file.
    module FailedTests
      # Of so many the details are kept: whoever has more will not go through them one by one.
      MOST = 100

      # Characters of a message, and of a line that repeats it. A diff of two pages is of no use in a list.
      LONGEST = 2000

      # An error of these says it all by its message.
      EXPECTATIONS = /\A(?:RSpec::Expectations|RSpec::Mocks|Minitest)::/
      COLORS = /\e\[[\d;]*m/

      class << self
        # Each has a `name`, the `file` and `line` where it is, the `error` and, as `run`, the arguments by which
        # `fast_rspec` runs it again. An error outside of all tests is a String, and has none of the others.
        def save(framework, failures, log = RuntimeLog.local)
          return unless (path = log.beside("failed-#{framework}"))
          return (File.delete(path) if File.file?(path)) if failures.empty?

          require 'json'
          log.make_directory
          tests = failures.first(MOST).map { |failure| describe(**failure) }
          RuntimeLog.replace_file(path, JSON.generate(count: failures.size, tests: tests))
        # An error's `message` is code of the project, and the exit code has to stand.
        rescue StandardError, ScriptError, SystemStackError => e
          FastRspec.debug { "failed tests not saved: #{e.class}" }
        end

        # Nil if the last run had none, or there was none. Otherwise their number and the first of them.
        def load(framework, log = RuntimeLog.local)
          path = log.beside("failed-#{framework}")
          return unless path && File.file?(path)

          require 'json'
          JSON.parse(File.read(path, encoding: Encoding::UTF_8), symbolize_names: true)
        rescue SystemCallError, JSON::ParserError => e
          Runner.say "failed tests not read: #{e.message}"
        end

        private

        def describe(error:, name: nil, file: nil, line: nil, run: [])
          file &&= Partition.relative(file).delete_prefix('./')
          { name: name && text(name), file: file && text(file), line: line_in(file, error) || line,
            message: message(error), run: run.map { |argument| text(argument) } }
        end

        # Where the test was when it failed, rather than where it begins.
        def line_in(file, error)
          return unless file && error.is_a?(Exception)

          error.backtrace.to_a.each do |frame|
            path, line = frame.b.match(/\A(.+?):(\d+)/)&.captures
            return line.to_i if path && Partition.relative(path).delete_prefix('./') == file.b
          end
          nil
        end

        def message(error)
          return text(error).strip[0, LONGEST] if error.is_a?(String)

          name = error.class.to_s
          kind = "#{name}: " unless EXPECTATIONS.match?(name)
          "#{kind}#{text(error.message.to_s).strip}"[0, LONGEST]
        end

        # Messages may be of any encoding, or bytes that somebody has read.
        def text(value)
          value = value.dup.force_encoding(Encoding::UTF_8) if value.encoding == Encoding::BINARY
          value.encode(Encoding::UTF_8, invalid: :replace, undef: :replace).scrub.gsub(COLORS, '')
        end
      end
    end
  end
end
