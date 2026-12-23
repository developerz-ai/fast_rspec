# frozen_string_literal: true

module Curl
  # Answers handles with a stub itself, when `perform` runs, and leaves the others to libcurl, all
  # of them at the same time.
  class WebMockCurlMulti < WebMock::HttpLibAdapters::CurbAdapter::OriginalCurlMulti
    ADAPTER = WebMock::HttpLibAdapters::CurbAdapter
    NATIVE_ADD = ADAPTER::OriginalCurlMulti.instance_method(:add)
    TOO_MANY_REDIRECTS = 47
    Queued = Struct.new(:easy, :signature, :stubbed, :followed)
    private_constant :ADAPTER, :NATIVE_ADD, :TOO_MANY_REDIRECTS, :Queued

    # Curl::Easy#perform uses a multi of its own; the handle has seen to the request already then.
    def add(easy)
      return super unless easy.is_a?(WebMockCurlEasy) && !easy.webmock_performing?

      webmock_enter(easy, 0) unless webmock_listed?(easy)
      self
    end

    def perform
      loop do
        webmock_answer(webmock_queue.shift.last) until webmock_queue.empty?
        result = super
        return result if webmock_queue.empty? # callbacks may have added more
      end
    end

    # Both `remove` and `close` end here.
    def _remove(easy)
      return super unless webmock_queue.delete(easy)

      webmock_let_go(easy)
      easy.webmock_forget_request
      self
    end

    def webmock_queued?(easy) = webmock_queue.key?(easy)

    private

    # rubocop:disable Lint/HashCompareByIdentity -- it is curb's own list
    def webmock_list(easy) = requests[easy.object_id] = easy

    def webmock_unlist(easy) = requests.delete(easy.object_id)

    def webmock_listed?(easy) = requests.key?(easy.object_id)
    # rubocop:enable Lint/HashCompareByIdentity

    def webmock_queue = @webmock_queue ||= {}.compare_by_identity

    def webmock_enter(easy, followed)
      signature = easy.webmock_signature
      stubbed = ADAPTER.answer(signature)
      if stubbed
        easy.multi = self
        webmock_list(easy)
        webmock_queue[easy] = Queued.new(easy, signature, stubbed, followed)
      else
        easy.webmock_watch(signature)
        NATIVE_ADD.bind_call(self, easy)
      end
    end

    # A handle is out of the queue before its callbacks run, which may add it again.
    def webmock_answer(queued)
      easy = queued.easy
      webmock_unlist(easy)
      queued.stubbed.raise_error_if_any
      address = easy.webmock_take(queued.signature, queued.stubbed)
      return webmock_finish(easy) unless address
      return webmock_finish(easy, result: TOO_MANY_REDIRECTS) if easy.webmock_too_many_redirects?(queued.followed)

      easy.webmock_go_to(address)
      webmock_enter(easy, queued.followed + 1)
    ensure
      webmock_let_go(easy) unless webmock_listed?(easy)
    end

    def webmock_finish(easy, result: nil)
      easy.webmock_return
      easy.webmock_forget_request
      easy.webmock_run_callbacks(result:, on_multi: true)
    end

    def webmock_let_go(easy)
      webmock_unlist(easy)
      easy.webmock_return
      easy.multi = nil if equal?(easy.multi)
    end
  end
end
