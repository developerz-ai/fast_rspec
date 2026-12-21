# frozen_string_literal: true

require 'fast_rspec/rspec/expectations'

module RSpec
  module Matchers
    # For testing matchers: `expect { expect(1).to eq(2) }.to fail_with(...)`.
    module FailMatchers
      def fail(&)
        raise_error(Expectations::ExpectationNotMetError, &)
      end

      def fail_with(message)
        raise_error(Expectations::ExpectationNotMetError, message)
      end

      def fail_including(*snippets)
        raise_error(Expectations::ExpectationNotMetError, a_string_including(*snippets))
      end
    end
  end
end
