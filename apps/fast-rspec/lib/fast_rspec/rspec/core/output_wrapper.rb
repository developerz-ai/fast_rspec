# frozen_string_literal: true

module RSpec
  module Core
    # Stands in for the output stream so that formatters keep writing to the right place when
    # the configured stream is replaced after they were created.
    class OutputWrapper
      attr_accessor :output

      def initialize(output)
        @output = output
      end

      def respond_to?(name, include_private = false) # rubocop:disable Style/OptionalBooleanParameter -- Ruby's signature
        output.respond_to?(name, include_private)
      end

      def respond_to_missing?(name, include_private = false)
        output.respond_to?(name, include_private)
      end

      def method_missing(name, ...)
        output.public_send(name, ...)
      end

      # IO defines these on every object through Kernel, so method_missing never sees them.
      (IO.instance_methods - Object.instance_methods + %i[display format printf print putc puts select warn
                                                          to_s inspect]).uniq.each do |name|
        next unless Object.method_defined?(name) || Object.private_method_defined?(name)

        class_eval "def #{name}(...) = output.public_send(:#{name}, ...)", __FILE__, __LINE__ # def print(...) = ...
      end
    end
  end
end
