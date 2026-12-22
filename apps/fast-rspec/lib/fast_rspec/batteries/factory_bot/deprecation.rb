# frozen_string_literal: true

module FactoryBot
  if defined?(::ActiveSupport)
    require 'active_support/deprecation'
    Deprecation = ::ActiveSupport::Deprecation.new('7.0', 'factory_bot')
  else
    # The part of ActiveSupport::Deprecation suites touch, for apps without it.
    Deprecation = Struct.new(:silenced) do
      def warn(message = nil, _callstack = nil)
        Kernel.warn("DEPRECATION WARNING: #{message}") unless silenced
      end
    end.new(false)
  end
end
