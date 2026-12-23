# frozen_string_literal: true

module WebMock
  class Config
    extend Scope::Scoped

    # What allow_net_connect! and disable_net_connect! decide.
    NET_CONNECT = %i[allow_net_connect allow_localhost allow disallow net_http_connect_on_start].freeze

    attr_accessor(*NET_CONNECT, :show_stubbing_instructions, :query_values_notation, :show_body_diff)

    # Whether allow_net_connect! or disable_net_connect! was called, or both are at their default.
    def net_connect_decided? = !@allow_net_connect.nil?

    def initialize
      @show_stubbing_instructions = true
      @show_body_diff = true
    end

    # Replaces every earlier exception: a second call without `allow:` drops the first one's list.
    # With a block, everything is as it was once that is done.
    def decide_net_connect(settings)
      before = NET_CONNECT.to_h { |name| [name, public_send(name)] }
      assign_net_connect(settings)
      return true unless block_given?

      begin
        yield
      ensure
        assign_net_connect(before)
      end
    end

    def scoped_copy = dup

    private

    def assign_net_connect(settings)
      NET_CONNECT.each { |name| public_send(:"#{name}=", settings[name]) }
    end
  end
end
