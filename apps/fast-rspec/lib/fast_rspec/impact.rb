# frozen_string_literal: true

require_relative 'base'

module FastRspec
  # `fast_rspec --changed`: runs the tests that a change since the last such run can affect. Each test class or
  # top-level group runs in a process of its own then, which reports the project's files that it used. The next
  # run compares their digests. What none of this can tell, all tests depend on. See docs/changed.md.
  #
  # Nothing in here is loaded without the option, and nobody else knows of it.
  module Impact
    autoload :Choice,    'fast_rspec/impact/choice'
    autoload :Lesson,    'fast_rspec/impact/lesson'
    autoload :Outline,   'fast_rspec/impact/outline'
    autoload :Outputs,   'fast_rspec/impact/outputs'
    autoload :Pool,      'fast_rspec/impact/pool'
    autoload :Prism,     'fast_rspec/impact/prism'
    autoload :Reads,     'fast_rspec/impact/reads'
    autoload :Record,    'fast_rspec/impact/record'
    autoload :Recording, 'fast_rspec/impact/recording'
    autoload :Report,    'fast_rspec/impact/report'
    autoload :Selection, 'fast_rspec/impact/selection'
    autoload :Session,   'fast_rspec/impact/session'
    autoload :Snapshot,  'fast_rspec/impact/snapshot'
    autoload :Suite,     'fast_rspec/impact/suite'
    autoload :Trace,     'fast_rspec/impact/trace'
    autoload :Tree,      'fast_rspec/impact/tree'

    # Why it is not to be had here, or nil if it is.
    def self.obstacle(config = FastRspec.configuration)
      return "needs worker processes, and here they are #{config.pool == :thread ? 'threads' : 'none'}" if
        RUBY_ENGINE != 'ruby' || config.pool != :fork

      "needs Ruby 3.3, or the gem 'prism' in the Gemfile" unless Outline.available?
    end
  end
end
