# frozen_string_literal: true

require 'open3'

module FastRspec
  module Impact
    # The files that the tests themselves write. That is no edit, though it is not always easy to tell.
    module Outputs
      # What a project may well keep out of git, and yet not write itself.
      SETTINGS = %r{(?:\A|/)(?:config/|\.env)}

      class << self
        # Those of the names of files that have changed while tests ran: git ignores them, and by the records no test
        # loads them.
        def among(names, records, root)
          names = names.reject { |name| name.match?(SETTINGS) || records.any? { |record| record.loaded?(name) } }
          names.empty? ? [] : ignored_by_git(names, root)
        end

        private

        def ignored_by_git(names, root)
          # Writes and reads at the same time: with thousands of names either pipe may be full.
          ignored, = Open3.capture2('git', '-C', root, 'check-ignore', '-z', '--stdin',
                                    stdin_data: names.join("\0"), err: File::NULL)
          ignored.split("\0")
        rescue Errno::ENOENT
          []
        end
      end
    end
  end
end
