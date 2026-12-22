# frozen_string_literal: true

module Minitest
  # A failed expectation. Inherits from Exception so a bare `rescue` in the code under test
  # cannot swallow it.
  class Assertion < Exception # rubocop:disable Lint/InheritException
    # Frames of assertion helpers, ours and the suite's own (`assert_costs`): the line worth
    # showing is the one that called the outermost of them.
    RE = /in [`'](?:[^']+[#.])?(?:assert|refute|flunk|pass|fail|raise|must|wont)/

    def error = self

    def location
      frames = Minitest.filter_backtrace(backtrace)
      helper = frames.rindex { |frame| frame.match?(RE) }
      frame = (helper ? frames[helper + 1] : frames.first) || frames.last || 'unknown:-1'
      frame.sub(/:in .*$/, '')
    end

    def result_code = result_label[0, 1]

    def result_label = 'Failure'
  end

  class Skip < Assertion
    def result_label = 'Skipped'
  end

  # Wraps whatever else a test raised.
  class UnexpectedError < Assertion
    include Compress

    BASE_RE = %r{#{Regexp.escape(Dir.pwd)}/}

    attr_accessor :error

    def initialize(error)
      super('Unexpected exception')
      self.error = error.is_a?(SystemStackError) ? shorten(error) : error
    end

    def backtrace = error.backtrace

    def message
      trace = Minitest.filter_backtrace(backtrace).join("\n    ").gsub(BASE_RE, '')
      "#{error.class}: #{error.message}\n    #{trace}"
    end

    def result_label = 'Error'

    private

    def shorten(overflow)
      trace = overflow.backtrace
      folded = compress(trace)
      overflow.exception("#{trace.size} -> #{folded.size}").tap { |error| error.set_backtrace(folded) }
    end
  end

  # A Ruby warning, under -Werror.
  class UnexpectedWarning < Assertion
    def result_label = 'Warning'
  end
end
