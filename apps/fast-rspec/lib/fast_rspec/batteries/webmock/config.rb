# frozen_string_literal: true

module WebMock
  class Config
    extend Scope::Scoped

    attr_accessor :allow_net_connect, :allow_localhost, :allow, :net_http_connect_on_start,
                  :show_stubbing_instructions, :query_values_notation, :show_body_diff

    # Whether allow_net_connect! or disable_net_connect! was called, or both are at their default.
    def net_connect_decided? = !@allow_net_connect.nil?

    def initialize
      @show_stubbing_instructions = true
      @show_body_diff = true
    end

    def scoped_copy = dup
  end
end
