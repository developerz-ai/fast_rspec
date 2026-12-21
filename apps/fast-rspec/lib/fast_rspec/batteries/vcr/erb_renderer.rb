# frozen_string_literal: true

module VCR
  class Cassette
    # `erb: true` or `erb: { name: value }`: cassettes with dynamic parts.
    class ERBRenderer
      # Shared, as a new Struct class per cassette would never be collected.
      VARIABLES = Hash.new { |structs, names| structs[names] = Struct.new(*names) { def context = binding } }
      private_constant :VARIABLES

      def initialize(raw_template, erb, cassette_name = nil)
        @raw_template = raw_template
        @erb = erb
        @cassette_name = cassette_name
      end

      def render
        return @raw_template if @raw_template.nil? || !@erb

        require 'erb'
        ERB.new(@raw_template).result(context)
      rescue NameError => e
        raise Errors::MissingERBVariableError,
              "The ERB in the #{@cassette_name} cassette file references undefined variable #{e.name}.  " \
              "Pass it to the cassette using :erb => #{variables.merge(e.name => 'some value').inspect}."
      end

      private

      def variables = @erb.is_a?(Hash) ? @erb : {}

      def context
        return TOPLEVEL_BINDING.dup if variables.empty?

        VARIABLES[variables.keys.map(&:to_sym)].new(*variables.values).context
      end
    end
  end
end
