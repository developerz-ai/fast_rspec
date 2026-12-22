# frozen_string_literal: true

module Faker
  # Renames generators without breaking the old names:
  #
  #   module Faker
  #     include Deprecator
  #     deprecate_generator('OldName', NewName)
  #   end
  module Deprecator
    class << self
      attr_writer :skip

      def included(base)
        super
        base.singleton_class.prepend(Constants)
      end

      def skip = @skip ||= false

      def skip_warning? = skip == true

      def skip_warning
        previous = skip
        self.skip = true
        yield
      ensure
        self.skip = previous
      end
    end

    # Answers for the deprecated names of the module it is prepended to.
    module Constants
      def deprecate_generator(old_generator_name, new_generator_constant)
        (@deprecated_generators ||= {})[old_generator_name.to_s] = new_generator_constant
      end

      def const_missing(name)
        replacement = @deprecated_generators&.fetch(name.to_s, nil)
        return super unless replacement

        unless Deprecator.skip_warning?
          $stdout.puts("DEPRECATION WARNING: #{self}::#{name} is deprecated. Use #{replacement} instead.")
        end
        replacement
      end
    end
    private_constant :Constants
  end
end
