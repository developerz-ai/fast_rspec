# frozen_string_literal: true

module RSpec
  module Core
    module Formatters
      # Colors text with ANSI escape codes, when colors are on.
      module ConsoleCodes
        COLORS = %i[black red green yellow blue magenta cyan white].freeze
        VT100_CODES = {
          **COLORS.each_with_index.to_h { |name, index| [name, 30 + index] },
          **COLORS.each_with_index.to_h { |name, index| [:"bold_#{name}", "1;#{30 + index}"] },
          bold: 1
        }.freeze
        VT100_CODE_VALUES = VT100_CODES.invert.freeze

        module_function

        # `:failure` and the like, by the configuration method holding the color.
        def config_colors_to_methods
          @config_colors_to_methods ||= Configuration.instance_methods.grep(/_color\z/).to_h do |method|
            [method.to_s.delete_suffix('_color').to_sym, method]
          end
        end

        # Accepts a code, the name of a color or the role of one in the configuration.
        def console_code_for(code_or_symbol)
          if (method = config_colors_to_methods[code_or_symbol])
            console_code_for(RSpec.configuration.__send__(method))
          elsif VT100_CODE_VALUES.key?(code_or_symbol)
            code_or_symbol
          else
            VT100_CODES.fetch(code_or_symbol) { console_code_for(:white) }
          end
        end

        def wrap(text, code_or_symbol)
          return text unless RSpec.configuration.color_enabled?

          "\e[#{console_code_for(code_or_symbol)}m#{text}\e[0m"
        end
      end
    end
  end
end
