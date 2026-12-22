# frozen_string_literal: true

module RSpec
  module Core
    module MemoizedHelpers
      # The declarations available in a group's body.
      module ClassMethods
        RESERVED_NAMES = %i[initialize to_s].freeze

        def let(name, &block)
          raise '#let or #subject called without a block' unless block

          name = name.to_sym
          raise ArgumentError, "#let or #subject called with reserved name `#{name}`" if RESERVED_NAMES.include?(name)

          definitions = MemoizedHelpers.module_for(self)
          # Redefining on purpose must not warn under `ruby -w`.
          definitions.__send__(:remove_method, name) if definitions.method_defined?(name, false)
          definitions.__send__(:define_method, name, &block)
          remove_method(name) if method_defined?(name, false)

          # `&nil` keeps a block given to the helper from reaching the definition.
          if block.arity == 1
            define_method(name) { __memoized.fetch_or_store(name) { super(RSpec.current_example, &nil) } }
          else
            define_method(name) { __memoized.fetch_or_store(name) { super(&nil) } }
          end
        end

        def let!(name, &)
          let(name, &)
          before { __send__(name) }
        end

        def subject(name = nil, &)
          return let(:subject, &) unless name

          let(name, &)
          alias_method :subject, name
          # With the alias in place `super` would call the method itself, forever.
          const_get(:NamedSubjectPreventSuper, false).__send__(:define_method, name) do
            raise NotImplementedError, '`super` in named subjects is not supported'
          end
        end

        def subject!(name = nil, &)
          subject(name, &)
          before { subject }
        end
      end
    end
  end
end
