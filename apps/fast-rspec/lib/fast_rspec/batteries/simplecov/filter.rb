# frozen_string_literal: true

module SimpleCov
  # Decides whether a source file is left out (add_filter) or belongs to a group (add_group).
  # Subclass it and define `matches?` for a custom rule.
  class Filter
    attr_reader :filter_argument

    def initialize(filter_argument)
      @filter_argument = filter_argument
    end

    def matches?(_source_file)
      raise 'The base filter class is not intended for direct use'
    end

    def passes?(source_file)
      warn "#{caller(1..1).first}: [DEPRECATION] #passes? is deprecated. Use #matches? instead."
      matches?(source_file)
    end

    def self.build_filter(filter_argument)
      return filter_argument if filter_argument.is_a?(Filter)

      class_for_argument(filter_argument).new(filter_argument)
    end

    def self.class_for_argument(filter_argument)
      case filter_argument
      when String then StringFilter
      when Regexp then RegexFilter
      when Array then ArrayFilter
      when Proc then BlockFilter
      else raise ArgumentError, 'You have provided an unrecognized filter type'
      end
    end
  end

  # Paths are matched from the project root down, so the project's own directory name never counts.
  class StringFilter < Filter
    def matches?(source_file) = source_file.project_filename.include?(filter_argument)
  end

  class RegexFilter < Filter
    def matches?(source_file) = filter_argument.match?(source_file.project_filename)
  end

  class BlockFilter < Filter
    def matches?(source_file) = filter_argument.call(source_file)
  end

  # Matches when any of its members does.
  class ArrayFilter < Filter
    def initialize(filter_argument)
      super(filter_argument.map { |argument| Filter.build_filter(argument) })
    end

    def matches?(source_file) = filter_argument.any? { |filter| filter.matches?(source_file) }
  end
end
