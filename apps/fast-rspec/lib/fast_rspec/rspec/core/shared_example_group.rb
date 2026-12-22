# frozen_string_literal: true

require 'fast_rspec/rspec/support/with_keywords_when_needed'

module RSpec
  module Core
    # What `shared_examples`/`shared_context` creates. A Module, so that it can also be given
    # to `config.include` and applied to groups by metadata.
    class SharedExampleGroupModule < Module
      attr_reader :definition

      def initialize(description, definition, metadata)
        super()
        @description = description
        @definition = definition
        @metadata = metadata
      end

      def inspect
        "#<#{self.class.name} #{@description.inspect}>"
      end
      alias to_s inspect

      def included(group)
        super
        include_in(group, group.metadata[:location], [], nil)
      end

      def include_in(group, inclusion_line, args, customization_block)
        group.update_inherited_metadata(@metadata) unless @metadata.empty?

        SharedExampleGroupInclusionStackFrame.with_frame(@description, inclusion_line) do
          RSpec::Support::WithKeywordsWhenNeeded.class_exec(group, *args, &@definition)
          group.class_exec(&customization_block) if customization_block
        end
      end
    end

    # Defines `shared_examples` and its aliases inside example groups.
    module SharedExampleGroup
      ALIASES = %i[shared_context shared_examples_for].freeze

      def shared_examples(name, *, &)
        if equal?(ExampleGroup) && RSpec::Support.thread_local_data[:in_example_group]
          raise 'Creating isolated shared examples from within a context is not allowed. ' \
                'Remove `RSpec.` prefix or move this to a top-level scope.'
        end

        RSpec.world.shared_example_group_registry.add(self, name, *, &)
      end
      ALIASES.each { |name| alias_method name, :shared_examples }

      # `RSpec.shared_examples`, and the same on `main` and Module unless monkey patching is off.
      module TopLevelDSL
        METHODS = [:shared_examples, *ALIASES].freeze

        class << self
          def definitions
            proc do
              METHODS.each do |method_name|
                define_method(method_name) do |name, *args, &block|
                  RSpec.world.shared_example_group_registry.add(:main, name, *args, &block)
                end
              end
            end
          end

          def exposed_globally?
            @exposed_globally ||= false
          end

          def expose_globally!
            return if exposed_globally?

            DSL.change_global_dsl(&definitions)
            @exposed_globally = true
          end

          def remove_globally!
            return unless exposed_globally?

            DSL.change_global_dsl { METHODS.each { |name| undef_method(name) } }
            @exposed_globally = false
          end
        end
      end
    end
  end

  singleton_class.class_exec(&Core::SharedExampleGroup::TopLevelDSL.definitions)
end

require_relative 'shared_example_group/registry'
