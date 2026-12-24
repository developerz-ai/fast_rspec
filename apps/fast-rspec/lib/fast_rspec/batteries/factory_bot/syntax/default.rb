# frozen_string_literal: true

module FactoryBot
  module Syntax
    # What FactoryBot itself answers to.
    module Default
      include Methods

      def define(&) = DSL.new.instance_eval(&)

      def modify(&)
        ModifyDSL.new.instance_eval(&)
      ensure
        # Any factory may descend from a modified one.
        Internal.factories.each(&:recompile)
      end

      # `self` inside FactoryBot.define.
      class DSL
        def factory(name, options = {}, &block)
          factory = Factory.new(name, options)
          proxy = DefinitionProxy.new(factory.definition)
          proxy.instance_eval(&block) if block
          Internal.register_factory(factory)

          proxy.child_factories.each do |child_name, child_options, child_block|
            factory(child_name, { parent: name }.merge(child_options), &child_block)
          end
        end

        def sequence(name, ...) = Internal.register_sequence(Sequence.new(name, ...))
        def trait(name, &) = Internal.register_trait(Trait.new(name, &))
        def before(...) = Internal.before(...)
        def after(...) = Internal.after(...)
        def callback(...) = Internal.callback(...)
        def to_create(&) = Internal.to_create(&)
        def skip_create = Internal.skip_create
        def initialize_with(&) = Internal.initialize_with(&)
      end

      # `self` inside FactoryBot.modify.
      class ModifyDSL
        def factory(name, _options = {}, &)
          definition = Internal.factory_by_name(name).definition.overridable
          DefinitionProxy.new(definition).instance_eval(&)
        end
      end
    end
  end
end
