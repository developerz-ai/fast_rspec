# frozen_string_literal: true

module RSpec
  module Matchers
    # Turns method names and argument lists into the words of a description.
    module EnglishPhrasing
      # Always a new string; callers append to it.
      def self.split_words(name) = name.to_s.tr('_', ' ')

      def self.list(obj)
        return " #{Support::ObjectFormatter.format(obj)}" if !obj || Struct === obj || Hash === obj

        items = Array(obj).map { |item| Support::ObjectFormatter.format(item) }
        case items.size
        when 0 then ''
        when 1 then " #{items.first}"
        when 2 then " #{items.join(' and ')}"
        else " #{items[0...-1].join(', ')}, and #{items.last}"
        end
      end
    end
  end
end
