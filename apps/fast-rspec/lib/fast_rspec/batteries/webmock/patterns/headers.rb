# frozen_string_literal: true

module WebMock
  # Declared headers must be present; extra request headers are fine unless none were declared.
  class HeadersPattern
    def self.build(pattern)
      matcher = PartialHash.from(pattern)
      matcher ? PartialHeadersPattern.new(matcher) : new(pattern)
    end

    def initialize(pattern)
      @pattern = Util::Headers.normalize_headers(pattern) || {}
    end

    def matches?(headers)
      return headers.nil? || headers.empty? if @pattern.empty?
      return false if headers.nil?

      # rubocop:disable-next Style/CaseEquality -- Regexps match too
      @pattern.all? { |name, value| headers.key?(name) && value === headers[name] }
    end

    def to_s = Util::Headers.sorted_headers_string(@pattern)

    def pp_to_s = Util::Headers.pp_headers_string(@pattern)
  end

  # with(headers: hash_including('X-Token' => /\Aab/)). Headers are text, so plain values compare
  # as text, and whatever has an === of its own with that.
  class PartialHeadersPattern
    KERNEL_METHOD = Kernel.instance_method(:method)
    TEXT = [String, Symbol, Numeric, TrueClass, FalseClass, NilClass].freeze
    SHOWN_AS_IS = [String, Array, Regexp, Module, Range, Proc].freeze
    private_constant :KERNEL_METHOD, :TEXT, :SHOWN_AS_IS

    def initialize(matcher)
      @name = matcher.is_a?(Matchers::HashExcludingMatcher) ? 'hash_excluding' : 'hash_including'
      @expected = matcher.declared.to_h { |name, value| [Util::Headers.normalize_name(name), header_value(name, value)] }
      @matcher = matcher.dup.tap { |copy| copy.instance_variable_set(:@expected, @expected) }
    end

    def matches?(headers) = @matcher == (headers || {})

    # The names given alone, as they were given, then the pairs. A value is described as declared,
    # never with a header it saw.
    def to_s
      names, pairs = @expected.partition { |_, value| any?(value) }
      arguments = names.map { |name, _| name.inspect }
      if pairs.any? || names.empty?
        arguments << "{#{pairs.map { |name, value| "#{name.inspect} => #{describe(value)}" }.join(', ')}}"
      end
      Util::Text.utf8("#{@name}(#{arguments.join(', ')})")
    end
    alias pp_to_s to_s

    private

    def header_value(name, value)
      case value
      when Array then header_values(name, value)
      when *TEXT then value.to_s
      else compares_itself?(value) ? value : value.to_s
      end
    end

    def header_values(name, values)
      if values.any? { |value| !(case value when *TEXT then true end) && compares_itself?(value) }
        raise ArgumentError, "hash_including and hash_excluding can't have matchers in an array of values, " \
                             "as given for #{name}"
      end

      values.size == 1 ? values.first.to_s : values.map(&:to_s).sort
    end

    # A URI or a Time has only the === every object has.
    def compares_itself?(value)
      KERNEL_METHOD.bind_call(value, :===).owner != Kernel
    rescue NameError # a BasicObject without respond_to?
      true
    end

    def any?(value)
      Matchers::AnyArgMatcher === value || Util::NestedMatchers.rspec_type(value) == 'AnyArgMatcher'
    end

    def describe(value)
      case value
      when *SHOWN_AS_IS then value.inspect
      when Kernel then description(value) || "#<#{value.class.name}>"
      else 'a custom matcher'
      end
    end

    def description(value)
      value.description if value.respond_to?(:description)
    rescue StandardError, NotImplementedError
      nil
    end
  end
end
