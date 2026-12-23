# frozen_string_literal: true

module FastRspec
  module Batteries
    module SimpleCov
      # Runs a configuration block as its receiver, as simplecov 1.x does, while methods of the
      # place the block was written in stay within reach, as they were in 0.22: the block may call
      # them, and they may call the receiver's DSL.
      module Dsl
        module_function

        def evaluate(receiver, &block)
          outer = block.binding.receiver
          return receiver.instance_exec(&block) if receiver.equal?(outer)

          with_fallback(receiver, outer) do
            with_fallback(outer, receiver) { receiver.instance_exec(&block) }
          end
        end

        # Sends what +object+ does not know to +other+ for the time of the block.
        def with_fallback(object, other)
          return yield if object.frozen?

          singleton = object.singleton_class
          return yield if singleton.method_defined?(:method_missing, false) ||
                          singleton.private_method_defined?(:method_missing, false)

          begin
            singleton.define_method(:method_missing) do |name, *args, **options, &blk|
              next other.__send__(name, *args, **options, &blk) if other.respond_to?(name, true)

              begin
                super(name, *args, **options, &blk)
              rescue NameError => e
                # A misspelled setting is to be found where it was written.
                e.set_backtrace(e.backtrace.drop_while { |line| line.start_with?(__FILE__) })
                raise
              end
            end
            fallback = singleton.instance_method(:method_missing)
            yield
          ensure
            remove(fallback, singleton)
          end
        end

        # Unless the block has defined one of its own since. A frozen class would raise, which would hide the
        # block's own error.
        def remove(fallback, singleton)
          return if singleton.frozen? || !singleton.method_defined?(:method_missing, false)

          singleton.remove_method(:method_missing) if singleton.instance_method(:method_missing) == fallback
        end
      end
    end
  end
end
