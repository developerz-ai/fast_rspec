# frozen_string_literal: true

module RSpec
  module Mocks
    # `allow_any_instance_of` and its kin. A class-wide replacement of the method records what
    # is wanted; the first call on an instance plays that back onto the instance's own proxy.
    module AnyInstance
      { 'chain' => %i[Chain],
        'error_generator' => %i[ErrorGenerator],
        'stub_chain' => %i[StubChain],
        'stub_chain_chain' => %i[StubChainChain],
        'expect_chain_chain' => %i[ExpectChainChain],
        'expectation_chain' => %i[ExpectationChain PositiveExpectationChain],
        'message_chains' => %i[MessageChains],
        'recorder' => %i[Recorder],
        'proxy' => %i[FluentInterfaceProxy Proxy] }.each do |file, constants|
        constants.each { |name| autoload name, "fast_rspec/rspec/mocks/any_instance/#{file}" }
      end

      def self.error_generator = @error_generator ||= ErrorGenerator.new
    end
  end
end
