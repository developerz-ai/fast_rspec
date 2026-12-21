# frozen_string_literal: true

require 'fast_rspec/rspec/support/method_signature_verifier'

module RSpec
  module Mocks
    # Refuses to expect arguments that the real method would not take.
    class VerifyingMessageExpectation < MessageExpectation
      # nil when the method is not verified.
      attr_accessor :method_reference

      ruby2_keywords def with(*args, &)
        super.tap do
          method_reference&.with_signature do |signature|
            verifier = Support::LooseSignatureVerifier.new(signature, sample_call(signature))
            error_generator.raise_invalid_arguments_error(verifier) unless verifier.valid?
          end
        end
      end

      private

      # `any_args` has to be widened to see whether the list could fit.
      def sample_call(signature)
        sample = [:an_arg] * signature.min_non_kw_args
        sample << :kw_args_hash if signature.required_kw_args.any?
        @argument_list_matcher.resolve_expected_args_based_on(sample)
      end
    end
  end
end
