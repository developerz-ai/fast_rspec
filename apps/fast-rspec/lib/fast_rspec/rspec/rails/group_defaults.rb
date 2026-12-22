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
          assign(group, :file_fixture_path, RSpec.configuration.file_fixture_path)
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
