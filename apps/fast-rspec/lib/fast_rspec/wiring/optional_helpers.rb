# frozen_string_literal: true

module FastRspec
  module Wiring
    # Copies of helper modules, for tests that never asked for them. A method of the same name that
    # the project has at the top level, or in a class that its test cases inherit from, comes
    # first, as it does without us. Whoever includes the original gets that, ahead of the copy.
    module OptionalHelpers
      class << self
        def of(helpers, names = helpers.public_instance_methods(false))
          Module.new.tap do |copy|
            hidden = helpers.private_instance_methods(false)
            [*names, *hidden].each { |name| add(copy, helpers.instance_method(name)) }
            copy.__send__(:private, hidden)
          end
        end

        def add(copy, original)
          copy.define_method(original.name) do |*args, **options, &block|
            next super(*args, **options, &block) if defined?(super)

            original.bind_call(self, *args, **options, &block)
          end
        end
      end
    end
  end
end
