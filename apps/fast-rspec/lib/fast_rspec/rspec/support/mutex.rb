# frozen_string_literal: true

module RSpec
  module Support
    # Keeps working while a spec stubs `Mutex.new`.
    class Mutex < ::Mutex
      define_singleton_method(:new, ::Mutex.method(:new).unbind.bind(self))
    end
  end
end
