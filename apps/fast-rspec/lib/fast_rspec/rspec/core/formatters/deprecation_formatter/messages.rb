# frozen_string_literal: true

module RSpec
  module Core
    module Formatters
      class DeprecationFormatter
        # Text given with `message:`. Messages of the same type, that is, which differ only in
        # the location they mention, count as the same deprecation.
        SpecifiedDeprecationMessage = Struct.new(:type) do
          def initialize(data)
            @message = data.message
            super(data.message.gsub(%r{(\w+/)+\w+\.rb:\d+}, ''))
          end

          def to_s
            return @message unless @message.lines.size > 1

            separator = '-' * 80
            "#{separator}\n#{@message.chomp}\n#{separator}"
          end

          def too_many_warnings_message = TOO_MANY_WARNINGS_NOTICE
        end

        # Text built from what was deprecated and its replacement.
        GeneratedDeprecationMessage = Struct.new(:type) do
          def initialize(data)
            @data = data
            super(data.deprecated)
          end

          def to_s
            sentences = ["#{@data.deprecated} is deprecated."]
            sentences << "Use #{@data.replacement} instead." if @data.replacement
            sentences << "Called from #{@data.call_site}." if @data.call_site
            sentences.join(' ')
          end

          def too_many_warnings_message
            "Too many uses of deprecated '#{type}'. #{DEPRECATION_STREAM_NOTICE}"
          end
        end
      end
    end
  end
end
