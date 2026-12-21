# frozen_string_literal: true

module Minitest
  # One method of one object, replaced for a while.
  class StubbedMethod
    def initialize(object, name)
      @object = object
      @name = name
      @original = "__minitest_stub__#{name}"
      @metaclass = object.singleton_class
    end

    def replace_with(body)
      define_forwarder if @object.respond_to?(@name) && @object.methods.none? { |known| known.to_s == @name.to_s }
      # Raises a NameError that names the object, where alias_method would name its singleton class.
      @metaclass.undef_method(@name) unless defined_here?
      @metaclass.alias_method(@original, @name)
      @metaclass.define_method(@name, &body)
      # Without the flag a trailing hash would reach a callable as a positional argument.
      @metaclass.__send__(:ruby2_keywords, @name) unless ENV['MT_KWARGS_HACK']
    end

    def restore
      @metaclass.undef_method(@name)
      @metaclass.alias_method(@name, @original)
      @metaclass.undef_method(@original)
    end

    private

    def defined_here? = @metaclass.method_defined?(@name) || @metaclass.private_method_defined?(@name)

    # A method that only method_missing knows needs a real one to alias.
    def define_forwarder
      @metaclass.define_method(@name) { |*args, **kwargs, &block| super(*args, **kwargs, &block) }
    end
  end
  private_constant :StubbedMethod

  def self.stubbed_method(object, name) = StubbedMethod.new(object, name)
end

class Object # rubocop:disable Style/OneClassPerFile -- upstream's API is a method on Object
  # Replaces a method of this object for the duration of the block:
  #
  #   Time.stub :now, Time.at(0) do … end
  #
  # A callable is called with the arguments; any other value is returned, after yielding
  # +block_args+ to the caller's block. The original stays reachable as __minitest_stub__<name>.
  def stub(name, value, *block_args, **block_kwargs)
    stubbed = Minitest.stubbed_method(self, name)
    stubbed.replace_with(lambda do |*args, &block|
      next value.call(*args, &block) if value.respond_to?(:call)

      block&.call(*block_args, **block_kwargs)
      value
    end)
    begin
      yield self
    ensure
      stubbed.restore
    end
  end
end
