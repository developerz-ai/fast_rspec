# frozen_string_literal: true

module FastRspec
  module Batteries
    module SimpleCov
      # Evaluates a configuration block against its receiver while the block keeps seeing the
      # methods and instance variables of the place it was written in. Methods defined there
      # may call the receiver's DSL too.
      module Dsl
        # Looks a name up on the receiver first, then in the block's own surroundings. Private
        # methods of Kernel stay: `__dir__`, `binding` and others answer for whoever calls them.
        class Context
          KEPT = %i[__send__ __id__ object_id == equal? ! != instance_exec
                    instance_variables instance_variable_get instance_variable_set].freeze
          OWN_VARIABLES = %i[@__receiver @__outer].freeze

          (public_instance_methods - KEPT).each { |name| undef_method name }

          def initialize(receiver, outer)
            @__receiver = receiver
            @__outer = outer
          end

          def instance_variables = super - OWN_VARIABLES

          def method_missing(name, ...)
            target = @__receiver.respond_to?(name) ? @__receiver : @__outer
            target.__send__(name, ...)
          end

          def respond_to_missing?(name, include_private = false)
            @__receiver.respond_to?(name, include_private) || @__outer.respond_to?(name, include_private)
          end
        end

        module_function

        def evaluate(receiver, &block)
          outer = block.binding.receiver
          return receiver.instance_exec(&block) if receiver.equal?(outer)

          context = Context.new(receiver, outer)
          copy_variables(outer, context)
          with_fallback(outer, receiver) { context.instance_exec(&block) }
        ensure
          copy_variables(context, outer) if context
        end

        def copy_variables(from, to)
          from.instance_variables.each do |name|
            value = from.instance_variable_get(name)
            to.instance_variable_set(name, value) unless to.instance_variable_get(name).equal?(value)
          end
        end

        # Lets helper methods defined next to the block call add_filter and the like.
        def with_fallback(outer, receiver)
          return yield if Context === outer || outer.frozen?

          singleton = outer.singleton_class
          return yield if singleton.method_defined?(:method_missing, false) ||
                          singleton.private_method_defined?(:method_missing, false)

          begin
            singleton.define_method(:method_missing) do |name, *args, **options, &blk|
              next super(name, *args, **options, &blk) unless receiver.respond_to?(name)

              receiver.public_send(name, *args, **options, &blk)
            end
            yield
          ensure
            singleton.remove_method(:method_missing)
          end
        end
      end
    end
  end
end
