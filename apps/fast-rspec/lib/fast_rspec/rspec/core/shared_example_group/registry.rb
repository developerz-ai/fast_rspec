# frozen_string_literal: true

module RSpec
  module Core
    module SharedExampleGroup
      # Shared groups by the context that defined them (`:main` at the top level) and name.
      class Registry
        def add(context, name, *metadata_args, &block)
          warn_about_missing_block(name) unless block
          if RSpec.configuration.shared_context_metadata_behavior == :trigger_inclusion
            return add_triggering_inclusion(context, name, metadata_args, block)
          end

          unless valid_name?(name)
            raise ArgumentError,
                  "Shared example group names can only be a string, symbol or module but got: #{name.inspect}"
          end

          store(context, name, block, Metadata.build_hash_from(metadata_args))
        end

        # Innermost context first, then the top level.
        def find(lookup_contexts, name)
          [*lookup_contexts, :main].each do |context|
            found = groups[context]&.fetch(name, nil)
            return found if found
          end
          nil
        end

        private

        # RSpec 2 behaviour: metadata makes matching groups include the shared one, and a
        # shared context with metadata needs no name.
        def add_triggering_inclusion(context, name, metadata_args, block)
          if valid_name?(name)
            shared = store(context, name, block, {})
          else
            shared = SharedExampleGroupModule.new(name, block, {})
            metadata_args.unshift(name)
          end

          RSpec.configuration.include(shared, *metadata_args) unless metadata_args.empty?
        end

        def store(context, name, block, metadata)
          warn_if_key_taken(context, name, block)
          (groups[context] ||= {})[name] = SharedExampleGroupModule.new(name, block, metadata)
        end

        def groups
          @groups ||= {}
        end

        def valid_name?(candidate)
          case candidate
          when String, Symbol, Module then true
          else false
          end
        end

        def warn_about_missing_block(name)
          RSpec.warning "Shared example group #{name} was defined without a block and will have no effect. " \
                        'Please define a block or remove the definition.'
        end

        def warn_if_key_taken(context, name, block)
          existing = groups[context]&.fetch(name, nil)
          return unless existing

          old_location = existing.definition.source_location.join(':')
          new_location = block.source_location.join(':')
          loaded_twice = old_location == new_location && RSpec.configuration.loaded_spec_files.include?(new_location)
          RSpec.warn_with(
            loaded_twice ? loaded_twice_message(name,
                                                old_location) : redefined_message(name, old_location, new_location),
            call_site: nil
          )
        end

        def loaded_twice_message(name, location)
          <<~WARNING
            WARNING: Your shared example group, '#{name}', defined at:
             #{location}
            was automatically loaded by RSpec because the file name
            matches the configured autoloading pattern (#{RSpec.configuration.pattern}),
            and is also being required from somewhere else. To fix this
            warning, either rename the file to not match the pattern, or
            do not explicitly require the file.
          WARNING
        end

        def redefined_message(name, old_location, new_location)
          <<~WARNING
            WARNING: Shared example group '#{name}' has been previously defined at:
              #{old_location}
            ...and you are now defining it at:
              #{new_location}
            The new definition will overwrite the original one.
          WARNING
        end
      end
    end
  end
end
