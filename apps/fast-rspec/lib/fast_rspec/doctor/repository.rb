# frozen_string_literal: true

require 'open3'
require 'pathname'

module FastRspec
  class Doctor
    # What git has of the project's files, and can bring back.
    class Repository
      def initialize(root)
        @root = File.realpath(root)
      end

      # The lines of the last commit, none for a file that is not in it. Nil if there is no repository.
      def committed(path)
        return unless inside?

        text, status = Open3.capture2('git', '-C', File.dirname(path), 'show', "HEAD:./#{File.basename(path)}",
                                      err: File::NULL, binmode: true)
        status.success? ? text.delete_prefix(Source::BOM).lines(chomp: true) : []
      rescue Errno::ENOENT
        [] # no git here, so nothing says what it has
      end

      private

      def inside?
        return @inside if defined?(@inside)

        @inside = Pathname(@root).ascend.any? { |directory| directory.join('.git').exist? }
      end
    end
  end
end
