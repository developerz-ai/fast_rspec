# frozen_string_literal: true

require 'fast_rspec/rspec/mocks/any_instance'

module RSpec
  module Mocks
    module AnyInstance
      # Does everything twice: for instances to come, through the recorder, and for those that
      # already have a proxy, directly.
      class Proxy
        def initialize(recorder, target_proxies)
          @recorder = recorder
          @target_proxies = target_proxies
        end

        def klass = @recorder.klass

        def stub(method_name_or_method_map, &block)
          if Hash === method_name_or_method_map
            method_name_or_method_map.each { |method_name, value| stub(method_name).and_return(value) }
          else
            on_all(:stub, [method_name_or_method_map], block) do |proxy|
              proxy.add_stub(method_name_or_method_map, &block)
            end
          end
        end

        def unstub(method_name)
          on_all(:unstub, [method_name]) { |proxy| proxy.remove_stub_if_present(method_name) }
        end

        def stub_chain(*chain, &block)
          on_all(:stub_chain, chain, block) { |proxy| StubChain.stub_chain_on(proxy.object, *chain, &block) }
        end

        def expect_chain(*chain, &block)
          on_all(:expect_chain, chain, block) { |proxy| ExpectChain.expect_chain_on(proxy.object, *chain, &block) }
        end

        # Which instance will get the message is open, so each is only prepared for it; the
        # recorder is what expects it.
        def should_receive(method_name, &block)
          on_all(:should_receive, [method_name], block) { |proxy| proxy.add_stub(method_name, &block) }
        end

        def should_not_receive(method_name, &block)
          on_all(:should_not_receive, [method_name], block) do |proxy|
            proxy.add_message_expectation(method_name, &block).never
          end
        end

        private

        StubChain = Mocks::StubChain
        ExpectChain = Mocks::ExpectChain
        private_constant :StubChain, :ExpectChain

        def on_all(method_name, args, block = nil, &)
          recorded = @recorder.__send__(method_name, *args, &block)
          FluentInterfaceProxy.new([recorded, *@target_proxies.map(&)])
        end
      end

      # Passes the calls that follow, such as `with` and `and_return`, on to each target.
      class FluentInterfaceProxy < BasicObject
        def initialize(targets)
          @targets = targets
        end

        def respond_to?(...) = @targets.first.respond_to?(...)

        def method_missing(name, *args, &block) # rubocop:disable Style/MissingRespondToMissing -- see `respond_to?`
          FluentInterfaceProxy.new(@targets.map { |target| target.__send__(name, *args, &block) })
        end
      end
    end
  end
end
