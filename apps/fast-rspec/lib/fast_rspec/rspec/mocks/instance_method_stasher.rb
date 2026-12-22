# frozen_string_literal: true

module RSpec
  module Mocks
    # Takes a method out of an object's singleton class and puts it back later.
    class InstanceMethodStasher
      attr_reader :original_method

      def initialize(object, method)
        @object = object
        @method = method
        @original_method = nil
      end

      def method_is_stashed? = !@original_method.nil?

      def stash
        return unless method_defined_directly_on_singleton?

        @original_method ||= Support.method_handle_for(@object, @method)
        singleton.__send__(:undef_method, @method)
      end

      def restore
        return unless @original_method

        singleton.__send__(:undef_method, @method) if singleton.method_defined?(@method)
        singleton.__send__(:define_method, @method, @original_method)
        @original_method = nil
      end

      private

      def singleton = @singleton ||= class << @object; self; end

      # A singleton method's owner can also be a class it was aliased from, on which it does not
      # exist under this name.
      def method_defined_directly_on_singleton?
        return false unless MethodReference.method_defined_at_any_visibility?(singleton, @method)

        owner = singleton.instance_method(@method).owner
        owner == singleton || !MethodReference.method_defined_at_any_visibility?(owner, @method)
      end
    end
  end
end
