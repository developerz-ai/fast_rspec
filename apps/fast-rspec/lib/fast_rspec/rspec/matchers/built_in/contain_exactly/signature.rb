# frozen_string_literal: true

module RSpec
  module Matchers
    module BuiltIn
      class ContainExactly
        # A number that is the same for any two pieces of plain data that match each other, so that only
        # those with the same one need to be compared. Others may share it.
        module Signature
          module_function

          # nil for what may match anything, such as a matcher, and for what contains it.
          def of(item, around = nil)
            case item
            when Integer, Symbol, nil, true, false then item.hash
            when String then item.hash if plain?(item, String)
            when Float then of_float(item)
            when Array then of_list(item, around) if plain?(item, Array)
            when Hash then of_list(item, around) if plain?(item, Hash)
            end
          end

          # A subclass, or an object that a test has given methods of its own, may be equal to anything. A hash that
          # compares by identity finds keys in its own way.
          def plain?(item, type)
            item.instance_of?(type) && item.singleton_methods.empty? && !(type == Hash && item.compare_by_identity?)
          end

          # 1.0 matches 1.
          def of_float(float) = (float.finite? && float == float.to_i ? float.to_i : float).hash

          # A sum, as the order of a hash is of no matter.
          def of_list(list, around)
            return if around&.any? { |collection| collection.equal?(list) } # one that contains itself

            around = [*around, list]
            sum = list.sum { |element| of(element, around) || (return nil) }
            [list.class, sum].hash
          end
        end
        private_constant :Signature
      end
    end
  end
end
