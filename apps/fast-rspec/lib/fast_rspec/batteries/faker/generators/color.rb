# frozen_string_literal: true

module Faker
  class Color < Base
    LIGHTNESS_LOOKUP = { light: 0.8, dark: 0.2 }.freeze
    # Which of chroma, intermediate and zero each channel takes, per 60° of hue.
    SEXTANTS = [[0, 1, 2], [1, 0, 2], [2, 0, 1], [2, 1, 0], [1, 2, 0], [0, 2, 1]].freeze
    private_constant :SEXTANTS

    fetches 'color', color_name: 'name'

    class << self
      # `:light`, `:dark`, or the options of `hsl_color`.
      def hex_color(args = nil)
        options = args.is_a?(Hash) ? args : { lightness: LIGHTNESS_LOOKUP[args] }.compact
        hsl_to_hex(hsl_color(**options))
      end

      def single_rgb_color = sample((0..255).to_a)

      def rgb_color = Array.new(3) { single_rgb_color }

      def hsl_color(hue: nil, saturation: nil, lightness: nil)
        [
          hue || sample((0..360).to_a),
          saturation&.clamp(0, 1) || rand.round(2),
          lightness&.clamp(0, 1) || rand.round(2)
        ]
      end

      def hsla_color = hsl_color << rand.round(1)

      private

      def hsl_to_hex(hsl)
        hue, saturation, lightness = hsl
        chroma = (1 - ((2 * lightness) - 1).abs) * saturation
        sextant = hue / 60
        levels = [chroma, chroma * (1 - ((sextant % 2) - 1).abs), 0]
        base = lightness - (0.5 * chroma)
        channels(sextant.to_i).map { |level| format('%02x', ((levels[level] + base) * 255).round) }.unshift('#').join
      end

      def channels(sextant) = sextant.between?(0, 4) ? SEXTANTS[sextant] : SEXTANTS.last
    end
  end
end
