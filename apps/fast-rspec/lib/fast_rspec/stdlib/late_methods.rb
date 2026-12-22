# frozen_string_literal: true

module FastRspec
  # Methods that a part of the stdlib defines on a core class or module, for suites that call them
  # without having required it. They wait in a module behind `owner`, which has to be the one that the
  # library defines them on: once it is loaded, its own come first.
  class LateMethods < Module
    def self.add(owner, library, *names) = owner.include(new(library, names))

    def initialize(library, names)
      super()
      @library = library
      names.each do |name|
        define_method(name) do |*args, **options, &block|
          require library
          public_send(name, *args, **options, &block)
        end
      end
    end

    # Suites look at the ancestors of their classes, and an anonymous one has another name in every run.
    def inspect = "#<#{self.class.name} #{@library}>"
    alias to_s inspect
  end
end
