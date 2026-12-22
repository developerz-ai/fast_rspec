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

    # Walks the stack in growing slices: the answer is nearly always within the first few frames.
    def self.first_non_rspec_line(skip_frames = 3, increment = 5)
      start = [skip_frames - FRAMES_OF_UPSTREAM, 1].max
      while (frames = caller_locations(start, increment))
        found = frames.find { |frame| !IGNORE_REGEX.match?(frame.path) }
        return found.to_s if found

        start += increment
        increment *= 2
      end
      raise 'No non-lib lines in stack'
    end
  end
end
