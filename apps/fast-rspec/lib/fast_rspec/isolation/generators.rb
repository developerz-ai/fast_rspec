# frozen_string_literal: true

module FastRspec
  module Isolation
    # Tests of Rails generators all write to one directory, which each of them empties first. They
    # know it by its path, so there is no copy per worker. Workers take turns: the one that empties
    # it keeps it until its unit ends, since examples may share what a `before(:all)` generated.
    module Generators
      # Rails' own test case, which ammeter and generator_spec also build upon.
      module Turns
        private

        def prepare_destination
          Generators.occupy(destination_root)
          super
        end
      end

      class << self
        def applies?
          Isolation.enabled?(:generators) && defined?(::Rails::Generators::Testing::Behavior) ? true : false
        end

        def prepare = ::Rails::Generators::Testing::Behavior.prepend(Turns)

        # Threads run such tests one after another anyway.
        def boot(_id) = @taking_turns = !Isolation.threads?

        def release(_id = nil)
          @occupied&.close
          @occupied = @parent = nil
        end

        # Locks the directory around it, which stays. One at a time: with two, workers could end up
        # waiting for each other.
        def occupy(destination)
          parent = File.dirname(File.expand_path(destination))
          return if !@taking_turns || parent == @parent

          release
          FileUtils.mkdir_p(parent)
          @occupied = File.open(parent)
          @occupied.flock(File::LOCK_EX)
          @parent = parent
        end
      end
    end
  end
end
