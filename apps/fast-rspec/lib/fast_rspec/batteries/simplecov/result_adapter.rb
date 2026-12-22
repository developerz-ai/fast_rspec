# frozen_string_literal: true

module SimpleCov
  # Brings what Coverage returns into the shape that is stored:
  #   { path => { "lines" => [...], "branches" => {...}, "methods" => {...} } }
  class ResultAdapter
    attr_reader :result

    def self.call(result) = new(result).adapt

    def initialize(result)
      @result = result
    end

    def adapt = result&.transform_values { |coverage| adapt_file(coverage) }

    private

    def adapt_file(coverage)
      return { 'lines' => coverage } if coverage.is_a?(Array)

      modes = coverage.transform_keys(&:to_s)
      modes['methods'] = adapt_methods(modes['methods']) if modes['methods']
      modes
    end

    # Coverage keys methods by class object, which neither JSON nor another process understands.
    # Anonymous classes lose their address: it differs from run to run.
    def adapt_methods(methods)
      methods.each_with_object({}) do |(key, hits), adapted|
        owner, *rest = key
        key = [module_name(owner).gsub(/0x\h+/, '0x0'), *rest] if owner.is_a?(Module)
        adapted[key] = adapted.fetch(key, 0) + hits
      end
    end

    def module_name(owner) = Module.instance_method(:to_s).bind_call(owner)
  end
end
