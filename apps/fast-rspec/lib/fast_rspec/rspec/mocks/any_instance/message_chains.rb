# frozen_string_literal: true

require 'fast_rspec/rspec/mocks/any_instance'

module RSpec
  module Mocks
    module AnyInstance
      # The recorded chains of one class, by method name.
      class MessageChains
        def initialize
          @chains_by_method_name = Hash.new { |hash, name| hash[name] = [] }
        end

        def [](method_name) = @chains_by_method_name[method_name]

        def add(method_name, chain)
          self[method_name] << chain
          chain
        end

        def remove_stub_chains_for!(method_name)
          self[method_name].reject! { |chain| StubChain === chain }
        end

        def has_expectation?(method_name) = self[method_name].any?(ExpectationChain)

        def each_unfulfilled_expectation_matching(method_name, *args)
          self[method_name].each do |chain|
            yield chain if !chain.expectation_fulfilled? && chain.matches_args?(*args)
          end
        end

        def all_expectations_fulfilled?
          @chains_by_method_name.each_value.all? { |chains| chains.all?(&:expectation_fulfilled?) }
        end

        def unfulfilled_expectations
          @chains_by_method_name.filter_map do |method_name, chains|
            method_name.to_s if ExpectationChain === chains.last && !chains.last.expectation_fulfilled?
          end
        end

        def received_expected_message!(method_name)
          self[method_name].each(&:expectation_fulfilled!)
        end

        def playback!(instance, method_name)
          self[method_name].each { |chain| chain.playback!(instance) }
        end
      end
    end
  end
end
