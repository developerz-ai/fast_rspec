# frozen_string_literal: true

module RSpec
  module Matchers
    module DSL
      # What a custom matcher gets for whatever it does not declare.
      module DefaultImplementations
        include BuiltIn::BaseMatcher::DefaultFailureMessages

        def diffable? = false
        def supports_block_expectations? = false
        def supports_value_expectations? = true
        def expects_call_stack_jump? = false

        def description
          "#{EnglishPhrasing.split_words(name)}#{EnglishPhrasing.list(expected)}#{chained_method_clause_sentences}"
        end

        private

        def chained_method_clause_sentences
          return '' unless Expectations.configuration.include_chain_clauses_in_custom_matcher_descriptions?

          @chained_method_clauses.map do |method_name, args|
            " #{EnglishPhrasing.split_words(method_name)}#{EnglishPhrasing.list(args)}"
          end.join
        end
      end
    end
  end
end
