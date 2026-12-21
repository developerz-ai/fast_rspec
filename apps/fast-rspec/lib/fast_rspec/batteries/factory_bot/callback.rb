# frozen_string_literal: true

module FactoryBot
  # A before/after hook. Its block takes the instance, the instance and evaluator, or nothing.
  class Callback
    attr_reader :name

    def initialize(name, block)
      @name = name.to_sym
      @block = block
    end

    def run(instance, evaluator)
      case @block.arity
      when 1, -1, -2 then syntax_runner.instance_exec(instance, &@block)
      when 2 then syntax_runner.instance_exec(instance, evaluator, &@block)
      else syntax_runner.instance_exec(&@block)
      end
    end

    def ==(other) = name == other.name && block == other.block

    protected

    attr_reader :block

    private

    def syntax_runner = @syntax_runner ||= SyntaxRunner.new
  end
end
