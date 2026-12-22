# frozen_string_literal: true

module RSpec
  module Support
    module WithKeywordsWhenNeeded
      class << self
        # `class_exec` that turns a trailing hash into keywords when the block declares some.
        ruby2_keywords def class_exec(klass, *args, &block)
          unless Hash === args.last && MethodSignature.new(block).has_kw_args_in?(args)
            return klass.class_exec(*args, &block)
          end

          *positional, keywords = args
          klass.class_exec(*positional, **keywords, &block)
        end
      end
    end
  end
end
