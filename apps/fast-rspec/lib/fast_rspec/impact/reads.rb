# frozen_string_literal: true

module FastRspec
  module Impact
    # Tells a trace which files are read rather than loaded, as by a test that searches the templates for keys
    # without a translation. Ruby has no event for that. The methods are replaced where they are, as `prepend`
    # would get in the way of a test that stubs `File.read`.
    module Reads
      module_function

      def follow(trace)
        require 'prism'
        wrap(IO.singleton_class, %i[read binread readlines foreach copy_stream], trace)
        wrap(File, [:initialize], trace) # also for File.open
        wrap(Prism.singleton_class, Prism.singleton_methods.grep(/_file/), trace)
      end

      def wrap(owner, names, trace)
        names.each do |name|
          original = owner.instance_method(name)
          owner.alias_method(name, name) # so that Ruby does not warn
          owner.define_method(name) do |*args, **options, &block|
            trace.read(args.first, caller_locations(1, 1).first)
            original.bind_call(self, *args, **options, &block)
          end
        end
      end
      private_class_method :wrap
    end
  end
end
