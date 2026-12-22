# frozen_string_literal: true

module Minitest
  module Assertions
    # Each expectation is a string, a regexp, or nil for "don't care".
    def assert_output(stdout = nil, stderr = nil, &)
      flunk 'assert_output requires a block to capture output.' unless block_given?

      out, err = capture_io(&)
      err_ok = stderr.nil? || __compare_output(stderr, err, 'In stderr')
      out_ok = stdout.nil? || __compare_output(stdout, out, 'In stdout')
      out_ok && err_ok
    rescue Assertion
      raise
    rescue StandardError => e
      raise UnexpectedError, e # or an enclosing assert_raises would take it for its own
    end

    def assert_silent(&) = assert_output('', '', &)

    # Returns what was written to $stdout and $stderr; misses subprocesses.
    def capture_io
      _synchronize do
        saved = [$stdout, $stderr]
        out = StringIO.new
        err = StringIO.new
        begin
          $stdout = out
          $stderr = err
          yield
          [out.string, err.string]
        ensure
          $stdout, $stderr = saved
        end
      end
    end

    # Redirects the file descriptors, so subprocesses are captured too. Slower.
    def capture_subprocess_io
      _synchronize do
        streams = [$stdout, $stderr]
        saved = streams.map(&:dup)
        files = %w[out err].map { |name| Tempfile.new(name) }
        begin
          streams.zip(files) { |stream, file| stream.reopen(file) }
          yield
          streams.each(&:rewind)
          files.map(&:read)
        ensure
          streams.zip(saved) { |stream, original| stream.reopen(original) }
          saved.each(&:close)
          files.each(&:close!)
        end
      end
    end

    private

    def __compare_output(expected, actual, stream)
      expected.is_a?(Regexp) ? assert_match(expected, actual, stream) : assert_equal(expected, actual, stream)
    end
  end
end
