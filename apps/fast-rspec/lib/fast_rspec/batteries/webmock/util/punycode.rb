# frozen_string_literal: true

module WebMock
  module Util
    # RFC 3492: the ASCII form of an internationalized host name, `bücher.example` → `xn--bcher-kva.example`.
    module Punycode
      BASE = 36
      T_MIN = 1
      T_MAX = 26
      SKEW = 38
      DAMP = 700
      INITIAL_BIAS = 72
      INITIAL_N = 128
      DIGITS = [*'a'..'z', *'0'..'9'].freeze

      module_function

      def host_to_ascii(host)
        host.unicode_normalize(:nfkc).downcase.split(/[.。]/, -1).map do |label|
          label.ascii_only? ? label : "xn--#{encode(label)}"
        end.join('.')
      end

      # RFC 3492, section 6.3.
      def encode(label) # rubocop:disable Metrics/AbcSize, Metrics/MethodLength -- reads best next to the RFC
        points = label.codepoints
        output = points.select { |point| point < INITIAL_N }.map(&:chr)
        basic = handled = output.size
        output << '-' if basic.positive?
        n = INITIAL_N
        delta = 0
        bias = INITIAL_BIAS
        while handled < points.size
          smallest = points.select { |point| point >= n }.min
          delta += (smallest - n) * (handled + 1)
          n = smallest
          points.each do |point|
            delta += 1 if point < n
            next unless point == n

            output << variable_length(delta, bias)
            bias = adapt(delta, handled + 1, handled == basic)
            delta = 0
            handled += 1
          end
          delta += 1
          n += 1
        end
        output.join
      end

      def variable_length(value, bias)
        digits = +''
        position = BASE
        loop do
          threshold = (position - bias).clamp(T_MIN, T_MAX)
          return digits << DIGITS[value] if value < threshold

          value, digit = (value - threshold).divmod(BASE - threshold)
          digits << DIGITS[threshold + digit]
          position += BASE
        end
      end

      def adapt(delta, points, first)
        delta = first ? delta / DAMP : delta / 2
        delta += delta / points
        steps = 0
        while delta > ((BASE - T_MIN) * T_MAX) / 2
          delta /= BASE - T_MIN
          steps += BASE
        end
        steps + (((BASE - T_MIN + 1) * delta) / (delta + SKEW))
      end
    end
  end
end
