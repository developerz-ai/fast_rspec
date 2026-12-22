# frozen_string_literal: true

module FactoryBot
  class Declaration
    # `name { "value" }`
    class Dynamic < Declaration
      def initialize(name, transient = false, block = nil) # rubocop:disable Style/OptionalBooleanParameter -- upstream signature
        super(name, transient)
        @block = block
      end

      def to_attributes = [Attribute::Dynamic.new(name, transient, @block)]

      protected

      def state = [name, transient, @block]
    end
  end
end
