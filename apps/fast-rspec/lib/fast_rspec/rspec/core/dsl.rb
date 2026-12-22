# frozen_string_literal: true

module RSpec
  module Core
    # Exposes `describe` and its aliases on RSpec and, unless monkey patching is disabled, on
    # `main` and Module.
    module DSL
      class << self
        attr_accessor :top_level

        def example_group_aliases
          @example_group_aliases ||= []
        end

        def exposed_globally?
          @exposed_globally ||= false
        end

        def expose_example_group_alias(name)
          return if example_group_aliases.include?(name)

          example_group_aliases << name
          RSpec.define_singleton_method(name) do |*args, &block|
            group = ExampleGroup.__send__(name, *args, &block)
            RSpec.world.record(group)
            group
          end
          expose_example_group_alias_globally(name) if exposed_globally?
        end

        def expose_globally!
          return if exposed_globally?

          example_group_aliases.each { |name| expose_example_group_alias_globally(name) }
          @exposed_globally = true
        end

        def remove_globally!
          return unless exposed_globally?

          names = example_group_aliases
          change_global_dsl { names.each { |name| undef_method(name) } }
          @exposed_globally = false
        end

        def expose_example_group_alias_globally(name)
          change_global_dsl do
            remove_method(name) if method_defined?(name, false)
            define_method(name) { |*args, &block| ::RSpec.__send__(name, *args, &block) }
          end
        end

        def change_global_dsl(&)
          top_level.singleton_class.class_exec(&)
          Module.class_exec(&)
        end
      end
    end
  end
end

RSpec::Core::DSL.top_level = self
