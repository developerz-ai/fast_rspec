# frozen_string_literal: true

require 'coverage'
require 'fast_rspec/batteries/simplecov/namespace'

module SimpleCov
  # Brings what Coverage returns into the shape that is stored:
  #   { path => { "lines" => [...], "branches" => {...}, "methods" => {...} } }
  class ResultAdapter
    attr_reader :result

    def self.call(result) = new(result).adapt

    def initialize(result)
      @result = result
    end

    def adapt = result&.to_h { |path, coverage| [path, adapt_file(path, coverage)] }

    private

    def adapt_file(path, coverage)
      return { 'lines' => coverage } if coverage.is_a?(Array)

      modes = coverage.transform_keys(&:to_s)
      modes['lines'] = lines_from(path, modes.delete('oneshot_lines')) if modes['oneshot_lines']
      modes['methods'] = adapt_methods(modes['methods']) if modes['methods']
      modes['branches'] = Combine::BranchesCombiner.combine(modes['branches'], {}) if modes['branches']
      modes
    end

    # +hit+: numbers of the lines that ran.
    def lines_from(path, hit)
      lines = line_stub(path)
      hit.each { |number| lines[number - 1] = 1 }
      lines
    end

    # 0 for every line that could run.
    def line_stub(path)
      Coverage.respond_to?(:line_stub) ? Coverage.line_stub(path) : []
    rescue Errno::ENOENT, SyntaxError
      []
    end

    # Coverage keys methods by class object, which neither JSON nor another process understands,
    # and lists one that several classes got from a macro once for each.
    def adapt_methods(methods)
      counted = methods.each_with_object({}) do |((owner, *rest), hits), adapted|
        key, count = adapted[rest.drop(1)]
        adapted[rest.drop(1)] = [key || [owner_name(owner), *rest], count.to_i + hits]
      end
      counted.values.to_h
    end

    # Anonymous classes lose their address: it differs from run to run.
    def owner_name(owner)
      return owner unless owner.is_a?(Module)

      class_name(owner).gsub(/0x\h+/, '0x0').sub(/\A#<Class:([A-Z_][\w:]*)>\z/, '\1')
    end

    # Ruby names a singleton class by calling `inspect` on what it belongs to. Liquid::Utils, for one,
    # has a method of that name that wants an argument.
    def class_name(owner)
      Module.instance_method(:to_s).bind_call(owner)
    rescue StandardError
      attached = owner.attached_object
      name = Module.instance_method(:name).bind_call(attached) if attached.is_a?(Module)
      name || Kernel.instance_method(:to_s).bind_call(owner)
    end
  end
end
