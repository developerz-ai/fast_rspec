# frozen_string_literal: true

module Faker
  class Avatar < Base
    SUPPORTED_FORMATS = %w[png jpg bmp].freeze

    def self.image(slug: nil, size: '300x300', format: 'png', set: 'set1', bgset: nil)
      raise ArgumentError, 'Size should be specified in format 300x300' unless size.match?(/\A[0-9]+x[0-9]+\z/)
      unless SUPPORTED_FORMATS.include?(format)
        raise ArgumentError, "Supported formats are #{SUPPORTED_FORMATS.join(', ')}"
      end

      slug ||= Lorem.words.join
      "https://robohash.org/#{slug}.#{format}?size=#{size}&set=#{set}#{"&bgset=#{bgset}" if bgset}"
    end
  end

  class LoremFlickr < Base
    SUPPORTED_COLORIZATIONS = %w[red green blue].freeze

    class << self
      def image(size: '300x300', search_terms: [], match_all: false)
        build_url(size, nil, search_terms, match_all)
      end

      def grayscale_image(size: '300x300', search_terms: ['all'], match_all: false)
        require_terms(search_terms, 'grayscale')
        build_url(size, 'g', search_terms, match_all)
      end

      def pixelated_image(size: '300x300', search_terms: ['all'], match_all: false)
        require_terms(search_terms, 'pixelated')
        build_url(size, 'p', search_terms, match_all)
      end

      def colorized_image(size: '300x300', color: 'red', search_terms: ['all'], match_all: false)
        require_terms(search_terms, 'colorized')
        unless SUPPORTED_COLORIZATIONS.include?(color)
          raise ArgumentError, "Supported colorizations are #{SUPPORTED_COLORIZATIONS.join(', ')}"
        end

        build_url(size, color, search_terms, match_all)
      end

      private

      def require_terms(terms, kind)
        raise ArgumentError, "Search terms must be specified for #{kind} images" unless terms.any?
      end

      def build_url(size, format, search_terms, match_all)
        raise ArgumentError, 'Size should be specified in format 300x300' unless size.match?(/\A[0-9]+x[0-9]+\z/)

        terms = search_terms.compact.join(',') if search_terms.any?
        ['https://loremflickr.com', format, *size.split('x'), terms, ('all' if match_all)].compact.join('/')
      end
    end
  end

  class Placeholdit < Base
    SUPPORTED_FORMATS = %w[png jpg gif jpeg].freeze

    class << self
      def image(size: '300x300', format: 'png', background_color: nil, text_color: nil, text: nil)
        background_color = generate_color if background_color == :random
        text_color = generate_color if text_color == :random
        check_image(size, format)
        check_color(:background_color, background_color)
        check_color(:text_color, text_color)

        path = ["#{size}.#{format}", background_color, text_color].compact.join('/')
        "https://via.placeholder.com/#{path}#{"?text=#{text}" if text}"
      end

      private

      def check_image(size, format)
        raise ArgumentError, 'Size should be specified in format 300x300' unless size.match?(/\A[0-9]+x[0-9]+\z/)
        return if SUPPORTED_FORMATS.include?(format)

        raise ArgumentError, "Supported formats are #{SUPPORTED_FORMATS.join(', ')}"
      end

      def check_color(name, color)
        return if color.nil? || color.match?(/\A(\h{3}|\h{6})\z/)

        raise ArgumentError, "#{name} must be a hex value without '#'"
      end

      def generate_color = format('%06x', rand * 0xffffff)
    end
  end
end
