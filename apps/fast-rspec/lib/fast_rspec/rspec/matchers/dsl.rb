# frozen_string_literal: true

require 'fast_rspec/rspec/support/with_keywords_when_needed'

module RSpec
  module Matchers
    # `RSpec::Matchers.define` and friends.
    module DSL
      autoload :DefaultImplementations, 'fast_rspec/rspec/matchers/dsl/default_implementations'
      autoload :Macros,                 'fast_rspec/rspec/matchers/dsl/macros'
      autoload :Matcher,                'fast_rspec/rspec/matchers/dsl/matcher'

      # The new matcher's messages read `new_name` where the original's read `old_name`, unless
      # the block rewords them.
      def alias_matcher(new_name, old_name, options = {}, &description_override)
        old_words = EnglishPhrasing.split_words(old_name)
        new_words = EnglishPhrasing.split_words(new_name)
        description_override ||= ->(description) { description.gsub(old_words, new_words) }

        define_method(new_name) do |*args, &block|
          matcher = __send__(old_name, *args, &block)
          matcher.matcher_name = new_name if matcher.respond_to?(:matcher_name=)
          (options[:klass] || AliasedMatcher).new(matcher, description_override)
        end
        ruby2_keywords new_name
      end

      def define_negated_matcher(negated_name, base_name, &)
        alias_matcher(negated_name, base_name, klass: AliasedNegatedMatcher, &)
      end

      def define(name, &declarations)
        warn_about_block_args(name, declarations)
        define_method(name) do |*expected, &block_arg|
          Matcher.new(name, declarations, self, *expected, &block_arg)
        end
      end
      alias matcher define

      private

      def warn_about_block_args(name, declarations)
        declarations.parameters.each do |type, arg_name|
          next unless type == :block

          RSpec.warning("Your `#{name}` custom matcher receives a block argument (`#{arg_name}`), " \
                        'but due to limitations in ruby, RSpec cannot provide the block. Instead, ' \
                        'use the `block_arg` method to access the block')
        end
      end

      # Example groups can define matchers of their own.
      RSpec.configure { |config| config.extend(self) } if RSpec.respond_to?(:configure)
    end
  end
end
