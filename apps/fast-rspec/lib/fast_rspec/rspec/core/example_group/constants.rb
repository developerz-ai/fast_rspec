# frozen_string_literal: true

require 'fast_rspec/rspec/support/recursive_const_methods'

module RSpec
  # Gives every group a readable constant name: `RSpec::ExampleGroups::Calculator::Add`.
  module ExampleGroups
    extend Support::RecursiveConstMethods

    class << self
      # @private
      def assign_const(group)
        scope = group.top_level? ? self : group.superclass
        scope.const_set(disambiguate(base_name_for(group), scope), group)
      end

      # @private
      def remove_all_constants
        constants.each { |name| __send__(:remove_const, name) }
      end

      # @private
      def base_name_for(group)
        return +'Anonymous' if group.description.empty?

        # `::Regexp`, as a group described by Regexp is a constant of this module.
        # The leading space makes the first word subject to the same rule as the others.
        name = " #{group.description}".gsub(/[^0-9a-zA-Z]+([0-9a-zA-Z])/) { ::Regexp.last_match(1).upcase }
        name.lstrip!
        name.gsub!(/\W/, '')
        name.sub!(/\A([^A-Z]|\z)/, 'Nested\1')
        name
      end

      private

      def disambiguate(name, scope)
        return name unless const_defined_on?(scope, name)

        name << '_2'
        name.next! while const_defined_on?(scope, name)
        name
      end
    end
  end
end
