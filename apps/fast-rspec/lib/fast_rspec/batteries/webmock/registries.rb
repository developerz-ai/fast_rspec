# frozen_string_literal: true

module WebMock
  # The stubs in force. The latest matching one wins; global stubs (VCR's) go before or after.
  class StubRegistry
    extend Scope::Scoped

    ORDERS = %i[before_local_stubs after_local_stubs].freeze

    attr_accessor :request_stubs

    def initialize
      @global_stubs = nil
      reset!
    end

    def global_stubs = @global_stubs ||= Hash.new { |stubs, order| stubs[order] = [] }

    def reset!
      @request_stubs = []
    end

    # The block answers every request it returns a response for, and lets the others through.
    def register_global_stub(order = :before_local_stubs, &block)
      raise ArgumentError, 'Wrong order. Use :before_local_stubs or :after_local_stubs' unless ORDERS.include?(order)

      global_stubs[order] << GlobalStub.new(block)
    end

    def register_request_stub(stub)
      request_stubs.unshift(stub)
      stub
    end

    def remove_request_stub(stub)
      request_stubs.delete(stub) || raise("Request stub \n\n #{stub} \n\n is not registered.")
    end

    def registered_request?(request_signature)
      (global_stubs[:before_local_stubs] + request_stubs + global_stubs[:after_local_stubs])
        .find { |stub| stub.request_pattern.matches?(request_signature) }
    end

    def response_for_request(request_signature)
      stub = registered_request?(request_signature)
      stub.response.dup.evaluate(request_signature) if stub
    end

    def scoped_copy
      copy = self.class.send(:new)
      copy.request_stubs = request_stubs.dup
      global_stubs.each { |order, stubs| copy.global_stubs[order].concat(stubs) }
      copy
    end
  end

  # A stub whose block both decides whether to answer and computes the answer. Matching keeps the
  # answer until the response is asked for, so the block runs once per request.
  class GlobalStub < RequestStub
    ANY_REQUEST = ->(_uri) { true }

    def initialize(block)
      super(:any, ANY_REQUEST)
      @answers = {}.compare_by_identity
      with { |request| keep(request, block.call(request)) }
      to_return { |request| @lock.synchronize { @answers.delete(request) } }
    end

    private

    def keep(request, answer)
      @lock.synchronize { @answers[request] = answer } if answer
    end
  end

  # Every request made since the last reset, stubbed or real.
  class RequestRegistry
    extend Scope::Scoped

    attr_accessor :requested_signatures

    def initialize
      @lock = Mutex.new
      reset!
    end

    # Waits for a request that is being recorded, and returns the new counter.
    def reset!
      @lock.synchronize do
        @executed = []
        @requested_signatures = Util::HashCounter.new
      end
    end

    def put(signature)
      @lock.synchronize { @executed << @requested_signatures.put(signature) }
      nil
    end

    # In the order they were made, repeats included.
    def executed_requests = @lock.synchronize { @executed.dup }.map(&:recorded).freeze

    def times_executed(request_pattern)
      # A stub's block is asked again what it was asked then, with the file or stream itself.
      live = PatternParts.of(request_pattern)&.any?(&:for_stub)
      requested_signatures.select do |signature|
        request_pattern.matches?(signature.serialized? && !live ? signature.recorded : signature)
      end.values.sum
    end

    def to_s
      return 'No requests were made.' if requested_signatures.hash.empty?

      totals = Hash.new(0)
      requested_signatures.each { |signature, times| totals[signature.to_s] += times }
      totals.map { |text, times| "#{text} was made #{times} time#{'s' unless times == 1}\n" }.join
    end

    def scoped_copy = self.class.send(:new)
  end

  # Blocks called after each request, by VCR and by users.
  class CallbackRegistry
    extend Scope::Scoped

    class << self
      def add_callback(options, block) = callbacks << { options:, block: }

      def callbacks = instance.list

      # With a client's name, those that want to hear of its requests.
      def any_callbacks?(lib = nil) = callbacks.any? { |callback| !callback[:options][:except]&.include?(lib) }

      def reset
        instance.list = []
      end

      def invoke_callbacks(options, request_signature, response)
        callbacks.each do |callback|
          wanted = callback[:options]
          next if wanted[:except]&.include?(options[:lib])
          next if wanted[:real_requests_only] && !options[:real_request]

          callback[:block].call(request_signature, response)
        end
      end
    end

    attr_accessor :list

    def initialize(list = [])
      @list = list
    end

    def scoped_copy = self.class.send(:new, list.dup)
  end
end
