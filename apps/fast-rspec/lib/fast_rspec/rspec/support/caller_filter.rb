# frozen_string_literal: true

require 'fast_rspec/rspec/support'

module RSpec
  # Finds the first stack frame that belongs to the user.
  class CallerFilter
    RSPEC_LIBS = %w[core mocks expectations support matchers rails].freeze
    ADDITIONAL_TOP_LEVEL_FILES = %w[autorun].freeze

    OWN_LIB_DIR = File.expand_path('../../..', __dir__)
    private_constant :OWN_LIB_DIR

    LIB_REGEX = %r{
      /lib/rspec/(?:#{(RSPEC_LIBS + ADDITIONAL_TOP_LEVEL_FILES).join('|')})(?:\.rb|/)|
      \A#{Regexp.escape(OWN_LIB_DIR)}/(?:fast_rspec|compat)(?:\.rb|/)
    }x

    IGNORE_REGEX = Regexp.union(LIB_REGEX, 'rubygems/core_ext/kernel_require.rb', '<internal:',
                                %r{/lib/ruby/[^/]+/bundled_gems\.rb})

    # Upstream's own two frames count towards `skip_frames`; ours has none, hence the offset.
    FRAMES_OF_UPSTREAM = 2
    private_constant :FRAMES_OF_UPSTREAM

    # Runs for every `receive`, so it looks at one frame at a time: the answer is nearly always
    # within the first few. Upstream takes slices, whose size is the second argument.
    def self.first_non_rspec_line(skip_frames = 3, _increment = 5)
      to_skip = skip_frames - FRAMES_OF_UPSTREAM - 1
      Thread.each_caller_location do |frame|
        next to_skip -= 1 if to_skip.positive?
        return frame.to_s unless IGNORE_REGEX.match?(frame.path)
      end
      raise 'No non-lib lines in stack'
    end
  end
end
