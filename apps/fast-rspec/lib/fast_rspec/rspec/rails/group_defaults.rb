# frozen_string_literal: true

module RSpec
  module Rails
    # What every group of the suite needs. Rails' test modules define a dozen class attributes
    # when they are included, which took most of the time to define a group; so they go into
    # RSpec's base class, once, and a group only gets what differs from its predecessors.
    module GroupDefaults
      BASE = RSpec::Core::ExampleGroup

      @seeded = {}

      class << self
        def included(group)
          super
          MinitestLifecycleAdapter.add_hooks(group)
          FixtureSupport.configure(group) if RSpec.configuration.use_active_record?
          assign_file_fixture_path(group, FileFixtureSupport.root)
        end

        # `ActiveStorage::FixtureSet.blob`, for fixture files, would look below test/.
        def assign_file_fixture_path(group, path)
          assign(group, :file_fixture_path, path)
          return unless defined?(::ActiveStorage::FixtureSet)

          blobs = ::ActiveStorage::FixtureSet
          blobs.file_fixture_path = path unless blobs.file_fixture_path.equal?(path)
        end

        # The first value becomes everyone's default: settings rarely change between groups.
        def assign(group, attribute, value)
          BASE.public_send(:"#{attribute}=", value) unless @seeded[attribute]
          @seeded[attribute] = true
          group.public_send(:"#{attribute}=", value) unless group.public_send(attribute).equal?(value)
        end
      end
    end

    RSpec::Core::ExampleGroup.include(FixtureSupport, FileFixtureSupport)
  end
end
