# frozen_string_literal: true

module VCR
  class Cassette
    # Named serializers or persisters; the built-in ones load when first used.
    class Registry
      def initialize
        @registered = {}
      end

      def [](name)
        @registered[name] ||= built_in(name) ||
                              raise(ArgumentError, "The requested VCR cassette #{self.class::KIND} " \
                                                   "(#{name.inspect}) is not registered.")
      end

      def []=(name, value)
        if @registered.key?(name)
          warn "WARNING: There is already a VCR cassette #{self.class::KIND} registered for #{name.inspect}. " \
               'Overriding it.'
        end
        @registered[name] = value
      end

      private

      def built_in(name)
        constant = self.class::BUILT_IN[name]
        self.class.const_get(constant) if constant
      end
    end
  end
end
