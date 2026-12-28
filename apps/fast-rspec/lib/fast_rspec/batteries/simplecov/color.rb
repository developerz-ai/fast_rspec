# frozen_string_literal: true

module SimpleCov
  # Percentages by how good they are, on terminals.
  module Color
    CODES = { red: 31, green: 32, yellow: 33 }.freeze

    module_function

    def enabled?(stream = $stderr)
      choice = ::SimpleCov.color if ::SimpleCov.respond_to?(:color) # the command may do without the settings
      return choice if [true, false].include?(choice)
      return false if set?('NO_COLOR')

      set?('FORCE_COLOR') || stream.tty?
    rescue IOError
      false # closed
    end

    def for_percent(percent)
      return :green if percent >= 90

      percent >= 75 ? :yellow : :red
    end

    def colorize(text, color, enabled: enabled?)
      enabled ? "\e[#{CODES.fetch(color)}m#{text}\e[0m" : text
    end

    def colorize_percent(percent, text = nil, enabled: enabled?)
      colorize(text || format('%.2f%%', percent), for_percent(percent), enabled: enabled)
    end

    def set?(name) = !ENV.fetch(name, '').empty?
  end
end
