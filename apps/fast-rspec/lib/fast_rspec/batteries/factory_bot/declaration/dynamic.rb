# frozen_string_literal: true

module FactoryBot
  class Declaration
    # `name { "value" }`
    class Dynamic < Declaration
      def initialize(name, ignored = false, block = nil) # rubocop:disable Style/OptionalBooleanParameter -- upstream signature
        super(name, ignored)
        @block = block
      end

      def to_attributes = [Attribute::Dynamic.new(name, ignored, @block)]

      protected

      def state = [name, ignored, @block]
    end
  end
end
