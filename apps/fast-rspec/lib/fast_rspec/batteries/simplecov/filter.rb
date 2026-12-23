# frozen_string_literal: true

require 'fast_rspec/batteries/simplecov/namespace'

module SimpleCov
  # Decides whether a source file is left out (skip), included (cover) or in a group (group).
  # Subclass it and define `matches?` for a custom rule.
  class Filter
    attr_reader :filter_argument

    def initialize(filter_argument)
      @filter_argument = filter_argument
    end

    def matches?(_source_file)
      raise NotImplementedError, 'The base filter class is not intended for direct use'
    end

    # True when the path is all it looks at, so a file can be judged before it is read.
    def path_only? = false

    def passes?(source_file)
      Deprecation.warn('#passes? is deprecated. Use #matches? instead.')
      matches?(source_file)
    end

    def self.build_filter(filter_argument, string_filter: StringFilter)
      case filter_argument
      when Filter then filter_argument
      when String then string_filter.new(filter_argument)
      when Array then ArrayFilter.new(filter_argument.map { |part| build_filter(part, string_filter: string_filter) })
      else class_for_argument(filter_argument).new(filter_argument)
      end
    end

    def self.class_for_argument(filter_argument)
      case filter_argument
      when String then StringFilter
      when Regexp then RegexFilter
      when Array then ArrayFilter
      when Proc then BlockFilter
      else raise ConfigurationError, 'You have provided an unrecognized filter type'
      end
    end
  end

  # A directory or file, by whole names: 'lib' matches lib/a.rb and app/lib/a.rb but not library/a.rb.
  # A bare name with a dot is the end of a file name, as in '_helper.rb'.
  class StringFilter < Filter
    def matches?(source_file) = pattern.match?(source_file.project_filename)

    def path_only? = true

    # The 0.22 names (`add_filter`, `add_group`) treated a string as a substring wherever it
    # occurred. The replacements (`skip`, `group`) match whole path names instead.
    def legacy? = false

    private

    def pattern
      @pattern ||= begin
        name = filter_argument.delete_prefix('/')
        if legacy?
          /#{Regexp.escape(filter_argument)}/
        else
          starts = name.include?('.') && !name.include?('/') ? '' : '(?:\A|/)'
          ends = name.end_with?('/') ? '' : '(?=[/.]|\z)'
          /#{starts}#{Regexp.escape(name)}#{ends}/
        end
      end
    end
  end

  # What `add_filter` and `add_group` used to mean by a string.
  class LegacyStringFilter < StringFilter
    def legacy? = true
  end

  # Sees the path from the project root, 'app/models/user.rb'. In 0.22 it began with a slash, so a
  # pattern anchored at one still gets it.
  class RegexFilter < Filter
    SLASH_ANCHORED = %r{\A(?:\^|\\A)\\?/}
    private_constant :SLASH_ANCHORED

    def initialize(filter_argument)
      super
      @slash = '/' if SLASH_ANCHORED.match?(filter_argument.source)
    end

    def matches?(source_file) = filter_argument.match?("#{@slash}#{source_file.project_filename}")

    def path_only? = true
  end

  class BlockFilter < Filter
    def matches?(source_file) = filter_argument.call(source_file)
  end

  # What a String means to `cover`.
  class GlobFilter < Filter
    def matches?(source_file)
      File.fnmatch?(filter_argument, source_file.project_filename, File::FNM_PATHNAME | File::FNM_EXTGLOB)
    end

    def path_only? = true
  end

  # Matches when any of its members does.
  class ArrayFilter < Filter
    def initialize(filter_argument)
      super(filter_argument.map { |argument| Filter.build_filter(argument) })
    end

    def matches?(source_file) = filter_argument.any? { |filter| filter.matches?(source_file) }

    def path_only? = filter_argument.all?(&:path_only?)
  end
end
