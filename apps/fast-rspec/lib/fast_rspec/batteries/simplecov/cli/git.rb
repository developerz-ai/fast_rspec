# frozen_string_literal: true

require 'open3'

module SimpleCov
  module CLI
    # The repository that the command runs in.
    module Git
      class Failed < StandardError; end

      class << self
        # What `git` prints, as bytes: file names and contents may be in any encoding.
        def call(*)
          output, error, status = Open3.capture3('git', *, binmode: true)
          return output if status.success?

          raise Failed, text(error).lines.first.to_s.strip
        rescue SystemCallError => e
          raise Failed, e.message
        end

        # Where the working tree begins; nil without one.
        def root
          text(call('rev-parse', '--show-toplevel')).chomp
        rescue Failed
          nil
        end

        # The branch that others start from, by its name here.
        def default_base
          text(call('symbolic-ref', '--short', 'refs/remotes/origin/HEAD')).chomp.delete_prefix('origin/')
        rescue Failed
          'main'
        end

        def text(bytes) = bytes.dup.force_encoding(Encoding::UTF_8).scrub
      end
    end
  end
end
