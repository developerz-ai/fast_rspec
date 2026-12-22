# frozen_string_literal: true

module RSpec
  module Core
    module Metadata
      # RSpec 2 keys, answered through the default proc of group hashes with a deprecation.
      module LegacyKeys
        EXAMPLE_GROUP_REPLACEMENT = "the example group's hash directly for the computed keys and " \
                                    '`:parent_example_group` to access the parent example group metadata'

        class << self
          # For a group's own hash, where :example_group means the group itself.
          def group_proc
            @group_proc ||= proc { |hash, key| lookup(hash, key) { hash } }
          end

          # For the group hash seen from an example, where it means the enclosing group.
          def example_group_proc
            @example_group_proc ||= proc { |hash, key| lookup(hash, key) { hash[:parent_example_group] } }
          end

          # Filters look keys up on the user's behalf, who then has nothing to fix.
          def silence
            data = RSpec::Support.thread_local_data
            previous = data[:silence_metadata_example_group_deprecations]
            data[:silence_metadata_example_group_deprecations] = true
            yield
          ensure
            data[:silence_metadata_example_group_deprecations] = previous
          end

          private

          def lookup(hash, key)
            case key
            when :example_group
              warn_about_example_group unless RSpec::Support
                                              .thread_local_data[:silence_metadata_example_group_deprecations]
              group = yield
              LegacyExampleGroupHash.new(group) if group
            when :example_group_block then renamed(hash, key, :block)
            when :describes then renamed(hash, key, :described_class)
            end
          end

          def warn_about_example_group
            RSpec.deprecate("The `:example_group` key in an example group's metadata hash",
                            replacement: EXAMPLE_GROUP_REPLACEMENT)
          end

          def renamed(hash, old_key, new_key)
            RSpec.deprecate("`metadata[:#{old_key}]`", replacement: "`metadata[:#{new_key}]`")
            hash[new_key]
          end
        end
      end
    end

    # What `metadata[:example_group]` returns on a group: RSpec 2's nested view of its hash.
    class LegacyExampleGroupHash
      include HashImitatable

      def initialize(metadata)
        @metadata = metadata
        parent = metadata[:parent_example_group]
        legacy_parent = parent && parent[:example_group]
        self[:example_group] = legacy_parent if legacy_parent
      end

      def to_h = super.merge(@metadata)

      private

      def directly_supports_attribute?(name) = name != :example_group

      def get_value(name) = @metadata[name]

      def set_value(name, value)
        @metadata[name] = value
      end
    end
  end
end
