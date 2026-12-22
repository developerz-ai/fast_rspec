# frozen_string_literal: true

module RSpec
  module Core
    # Extended by modules that want to use `let`, `before`, … : the calls are recorded and
    # replayed on every group that includes the module.
    module SharedContext
      Recording = Struct.new(:method_name, :args, :block) do
        def playback_onto(group)
          group.__send__(method_name, *args, &block)
        end
      end

      def included(group)
        super
        __shared_context_recordings.each { |recording| recording.playback_onto(group) }
      end

      # @private
      def __shared_context_recordings
        @__shared_context_recordings ||= []
      end

      [*Hooks.instance_methods(false), *MemoizedHelpers::ClassMethods.instance_methods(false),
       :describe, :context].each do |name|
        define_method(name) do |*args, &block|
          __shared_context_recordings << Recording.new(name, args, block)
        end
      end
    end
  end

  SharedContext = Core::SharedContext
end
