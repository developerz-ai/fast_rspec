# frozen_string_literal: true

module RSpec
  module Core
    # Runs a block against throwaway global state, for tools that test RSpec extensions with RSpec.
    module Sandbox
      class << self
        def sandboxed
          outer = [RSpec.configuration, RSpec.world, RSpec.current_example]
          RSpec.configuration = Configuration.new
          RSpec.world = World.new(RSpec.configuration)
          yield RSpec.configuration
        ensure
          RSpec.configuration, RSpec.world, RSpec.current_example = outer
        end
      end
    end
  end
end
