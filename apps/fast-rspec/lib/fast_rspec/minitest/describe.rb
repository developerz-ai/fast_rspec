# frozen_string_literal: true

module Kernel
  private

  # Opens a spec: `describe Cart, :total do … end`. Nested ones inherit from the outer.
  def describe(desc, *additional_desc, &)
    stack = Minitest::Spec.describe_stack
    outer = stack.last || (self if is_a?(Class) && is_a?(Minitest::Spec::DSL))
    parent = outer || Minitest::Spec.spec_type(desc, *additional_desc)

    spec = parent.create([outer, desc, *additional_desc].compact.join('::'), desc)
    stack.push(spec)
    begin
      spec.class_eval(&)
    ensure
      stack.pop
    end
    spec
  end
end
