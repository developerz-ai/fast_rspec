# frozen_string_literal: true

module RSpec
  module Rails
    # Takes a module's place in `config.include`, and includes the real one along with itself.
    # That keeps its rank among the modules a suite includes, while the module and the part of
    # Rails it is built on load only once a group of its type exists.
    class DeferredInclusion < Module
      # The block returns the modules.
      def initialize(&modules)
        super(&nil) # Module.new would run the block
        @modules = modules
      end

      def included(group)
        super
        @modules.call.each { |mod| group.include(mod) unless group < mod }
      end
    end
  end
end
