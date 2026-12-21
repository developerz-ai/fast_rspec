# frozen_string_literal: true

require 'fast_rspec/rspec/support/ruby_features'

module RSpec
  module Support
    # What arguments a Method, UnboundMethod or Proc takes.
    class MethodSignature
      INFINITY = Float::INFINITY

      attr_reader :min_non_kw_args, :max_non_kw_args, :optional_kw_args, :required_kw_args

      def initialize(method)
        @method = method
        @optional_kw_args = []
        @required_kw_args = []
        classify_parameters
      end

      def non_kw_args_arity_description
        case max_non_kw_args
        when min_non_kw_args then min_non_kw_args.to_s
        when INFINITY then "#{min_non_kw_args} or more"
        else "#{min_non_kw_args} to #{max_non_kw_args}"
        end
      end

      def valid_non_kw_args?(positional_arg_count, optional_max_arg_count = positional_arg_count)
        positional_arg_count.nil? ||
          (min_non_kw_args <= positional_arg_count && optional_max_arg_count <= max_non_kw_args)
      end

      def description
        @description ||= [
          ("arity of #{non_kw_args_arity_description}" unless max_non_kw_args.zero?),
          keyword_description('optional', optional_kw_args),
          keyword_description('required', required_kw_args),
          ('any additional keyword args' if arbitrary_kw_args?)
        ].compact.join(' and ')
      end

      def missing_kw_args_from(given_kw_args) = required_kw_args - given_kw_args

      def invalid_kw_args_from(given_kw_args)
        arbitrary_kw_args? ? [] : given_kw_args - @allowed_kw_args
      end

      # Whether Ruby would treat the trailing hash as keywords, or the caller probably meant it
      # to: a flagged hash, one too many positionals, or nothing but known keys.
      def has_kw_args_in?(args)
        last = args.last
        return false unless Hash === last && could_contain_kw_args?(args)

        args.size > max_non_kw_args || Hash.ruby2_keywords_hash?(last) || arbitrary_kw_args? ||
          last.each_key.all? { |key| @allowed_kw_args.include?(key) }
      end

      def could_contain_kw_args?(args)
        args.size > min_non_kw_args && (arbitrary_kw_args? || @allowed_kw_args.any?)
      end

      def arbitrary_kw_args? = @allows_any_kw_args
      def unlimited_args? = max_non_kw_args == INFINITY

      private

      def classify_parameters
        kinds = @method.parameters.group_by(&:first).transform_values { |list| list.map { |_, name| name } }
        @required_kw_args = kinds.fetch(:keyreq, [])
        @optional_kw_args = kinds.fetch(:key, [])
        @allowed_kw_args = @required_kw_args + @optional_kw_args
        @allows_any_kw_args = kinds.key?(:keyrest)
        @min_non_kw_args = kinds.fetch(:req, []).size
        @max_non_kw_args = kinds.key?(:rest) ? INFINITY : @min_non_kw_args + kinds.fetch(:opt, []).size
        classify_arity if kinds.empty?
      end

      # JRuby lists no parameters for Java methods, only an arity.
      def classify_arity
        arity = @method.arity
        @min_non_kw_args = arity.negative? ? ~arity : arity
        @max_non_kw_args = arity.negative? ? INFINITY : arity
      end

      def keyword_description(kind, names)
        "#{kind} keyword args (#{names.map(&:inspect).join(', ')})" if names.any?
      end
    end

    # A block that yields to callers with fewer arguments pads them with nil, so its optional
    # and "required" parameters all count as expected.
    class BlockSignature < MethodSignature
      private

      def classify_parameters
        super
        @min_non_kw_args = @max_non_kw_args unless unlimited_args?
      end
    end
  end
end
