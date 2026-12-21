# frozen_string_literal: true

require 'fast_rspec/rspec/support/method_signature_verifier'

module RSpec
  module Support
    module WithKeywordsWhenNeeded
      class << self
        # `class_exec` that turns a trailing hash into keywords when the block declares some.
        ruby2_keywords def class_exec(klass, *args, &block)
          return klass.class_exec(*args, &block) unless MethodSignature.new(block).has_kw_args_in?(args)

          *positional, keywords = args
          klass.class_exec(*positional, **keywords, &block)
        end
      end
    end
  end
end
