# frozen_string_literal: true

module RSpec
  module Core
    # Formatters turn notifications into output. One is a class that takes an output stream,
    # is registered with the notifications it wants, and has a method for each of them.
    module Formatters
      {
        DocumentationFormatter: 'documentation_formatter', HtmlFormatter: 'html_formatter',
        FallbackMessageFormatter: 'fallback_message_formatter', ProgressFormatter: 'progress_formatter',
        ProfileFormatter: 'profile_formatter', JsonFormatter: 'json_formatter',
        BisectDRbFormatter: 'bisect_drb_formatter', BisectProgressFormatter: 'bisect_progress_formatter',
        ExceptionPresenter: 'exception_presenter', FailureListFormatter: 'failure_list_formatter',
        SnippetExtractor: 'snippet_extractor', SyntaxHighlighter: 'syntax_highlighter',
        DeprecationFormatter: 'deprecation_formatter', BaseFormatter: 'base_formatter',
        BaseTextFormatter: 'base_text_formatter', BaseBisectFormatter: 'base_bisect_formatter',
        BisectDebugFormatter: 'bisect_progress_formatter',
        Protocol: 'protocol'
      }.each { |name, file| autoload name, "fast_rspec/rspec/core/formatters/#{file}" }

      def self.register(formatter_class, *notifications)
        Loader.formatters[formatter_class] = notifications
      end
    end
  end
end

require_relative 'formatters/loader'
