# frozen_string_literal: true

module RSpec
  module Core
    class ExampleGroup
      # The body of a group: declaring examples, nested groups and shared examples.
      module Definition
        EXAMPLE_METHODS = {
          example: {}, it: {}, specify: {},
          focus: { focus: true }, fexample: { focus: true }, fit: { focus: true }, fspecify: { focus: true },
          xexample: { skip: 'Temporarily skipped with xexample' },
          xit: { skip: 'Temporarily skipped with xit' },
          xspecify: { skip: 'Temporarily skipped with xspecify' },
          skip: { skip: true }, pending: { pending: true }
        }.freeze

        EXAMPLE_GROUP_METHODS = {
          example_group: {}, describe: {}, context: {},
          xdescribe: { skip: 'Temporarily skipped with xdescribe' },
          xcontext: { skip: 'Temporarily skipped with xcontext' },
          fdescribe: { focus: true }, fcontext: { focus: true }
        }.freeze

        # Shared by all examples without any, which is most of them.
        NO_METADATA = {}.freeze
        private_constant :NO_METADATA

        # nil on ExampleGroup itself. Whoever gets the hash may change it, so the examples
        # defined so far, which must not see that, take their copies first.
        def metadata
          if @deferred_examples
            examples = @deferred_examples
            @deferred_examples = nil
            examples.each(&:metadata)
          end
          own_metadata
        end

        # @private
        # The same hash, for reading only.
        def own_metadata = @metadata

        # @private
        # What the example with this index has of it, also when it builds its own late: the name of a
        # shared group is set once its body is through, so only for examples that are added later.
        def inheritable_metadata(index)
          return own_metadata if @last_unnamed.nil? || index > @last_unnamed

          own_metadata.dup.tap { |copy| copy.delete(:shared_group_name) }
        end

        # @private
        def shared_group_name=(name)
          @last_unnamed = next_runnable_index_for(nil) unless own_metadata.key?(:shared_group_name)
          own_metadata[:shared_group_name] = name
        end

        # @private
        def defer_metadata_of(example)
          (@deferred_examples ||= []) << example
        end

        # @private
        def with_replaced_metadata(metadata)
          original = @metadata
          @metadata = metadata
          yield
        ensure
          @metadata = original
        end

        def described_class = own_metadata.fetch(:described_class)
        def file_path = own_metadata.fetch(:file_path)
        def location = own_metadata.fetch(:location)
        def id = Metadata.id_from(own_metadata)

        def description
          RSpec.configuration.format_docstrings_block.call(own_metadata[:description])
        end

        def define_example_method(name, extra_metadata = {})
          redefine_singleton_method(name) do |description = nil, *args, &block|
            next Example.new(self, description, NO_METADATA, block) if block && args.empty? && extra_metadata.empty?

            metadata = Metadata.build_hash_from(args)
            metadata[:skip] = Pending::NOT_YET_IMPLEMENTED unless block
            metadata.update(extra_metadata)
            Example.new(self, description, metadata, block)
          end
        end

        def define_example_group_method(name, extra_metadata = {})
          redefine_singleton_method(name) do |description = nil, *args, &block|
            extra = args.last.is_a?(Hash) ? extra_metadata.merge(args.pop) : extra_metadata.dup
            args << extra
            next subclass(self, description, args, children, &block) unless equal?(ExampleGroup)

            as_top_level(name) { subclass(self, description, args, RSpec.world.example_groups, &block) }
          end
          DSL.expose_example_group_alias(name)
        end

        def define_nested_shared_group_method(new_name, report_label = 'it should behave like')
          redefine_singleton_method(new_name) do |shared_name, *args, &customization_block|
            call_site = caller
            group = example_group("#{report_label} #{shared_name}", caller: call_site) do
              find_and_eval_shared('examples', shared_name, call_site.first, *args, &customization_block)
            end
            group.shared_group_name = shared_name
            group
          end
        end

        def include_context(name, ...)
          find_and_eval_shared('context', name, caller(1, 1).first, ...)
        end

        def include_examples(name, ...)
          find_and_eval_shared('examples', name, caller(1, 1).first, ...)
        end

        # @private
        def find_and_eval_shared(label, name, inclusion_location, *args, &customization_block)
          shared = RSpec.world.shared_example_group_registry.find(parent_groups, name)
          raise ArgumentError, "Could not find shared #{label} #{name.inspect}" unless shared

          shared.include_in(self, Metadata.relative_path(inclusion_location), args, customization_block)
        end

        # @private
        # Metadata from a shared context reaches what is already in the group, but never
        # replaces what the group or an example set for itself.
        def update_inherited_metadata(updates)
          metadata.update(updates) do |key, current, inherited|
            @user_metadata.key?(key) ? current : inherited
          end
          RSpec.configuration.configure_group(self)
          examples.each { |example| example.update_inherited_metadata(updates) }
          children.each { |group| group.update_inherited_metadata(updates) }
        end

        # @private
        # Suites that test macros build groups with it that the world never hears of.
        def subclass(parent, description, args, registration_collection, &block)
          group = Class.new(parent)
          group.set_it_up(description, args, registration_collection, &block)
          group.module_exec(&block) if block
          # After the body, so that `let` wins over methods of modules included by it.
          MemoizedHelpers.define_helpers_on(group)
          group
        end

        # @private
        def set_it_up(description, args, registration_collection, &)
          ensure_example_groups_are_configured
          registration_collection << self

          @user_metadata = Metadata.build_hash_from(args)
          @metadata = Metadata::ExampleGroupHash.create(superclass.own_metadata, @user_metadata, superclass,
                                                        description, *args, &)
          config = RSpec.configuration
          config.apply_derived_metadata_to(@metadata)
          ExampleGroups.assign_const(self)
          config.configure_group(self)
        end

        # @private
        # Late, to give spec_helper the chance to choose other frameworks.
        def ensure_example_groups_are_configured
          return if ExampleGroup.class_variable_defined?(:@@example_groups_configured)

          RSpec.configuration.configure_mock_framework
          RSpec.configuration.configure_expectation_framework
          ExampleGroup.class_variable_set(:@@example_groups_configured, true) # rubocop:disable Style/ClassVars -- upstream's suite resets it
        end

        private

        # Without the warning Ruby gives for redefining, and without hiding an inherited one.
        def redefine_singleton_method(name, &)
          singleton_class.__send__(:remove_method, name) if singleton_class.method_defined?(name, false)
          define_singleton_method(name, &)
        end

        def as_top_level(name)
          thread_data = RSpec::Support.thread_local_data
          if thread_data[:in_example_group]
            raise 'Creating an isolated context from within a context is not allowed. Change ' \
                  "`RSpec.#{name}` to `#{name}` or move this to a top-level scope."
          end

          begin
            thread_data[:in_example_group] = true
            yield
          ensure
            thread_data.delete(:in_example_group)
          end
        end
      end
    end
  end
end
