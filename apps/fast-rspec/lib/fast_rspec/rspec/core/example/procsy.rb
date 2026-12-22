# frozen_string_literal: true

module RSpec
  module Core
    class Example
      # What `around` hooks receive: runs the example when called, can be passed as a block
      # (`transaction(&example)`) and otherwise answers for the example.
      class Procsy
        attr_reader :example

        (Example.public_instance_methods(false) - %i[run inspect to_s]).each do |name|
          define_method(name) { |*args, &block| @example.__send__(name, *args, &block) }
        end

        (Proc.public_instance_methods(false) - %i[call inspect to_s to_proc]).each do |name|
          define_method(name) { |*args, &block| @proc.__send__(name, *args, &block) }
        end

        def initialize(example, &block)
          @example = example
          @proc = block
          @executed = false
        end

        def call(...)
          @executed = true
          @proc.call(...)
        end
        alias run call

        def to_proc = method(:call).to_proc

        # @private
        def wrap(&) = self.class.new(example, &)

        def executed? = @executed

        def inspect = @example.inspect.gsub('Example', 'Example::Procsy')
      end
    end
  end
end
