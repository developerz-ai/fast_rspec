# frozen_string_literal: true

module FastRspec
  module Runner
    class Partition
      # How far the name of a test class or top-level group can be trusted to mean the same one in another run.
      module Names
        # Minitest classes of one name are numbered in the order in which their files were loaded. With other files,
        # or one more class, the same number is another class.
        NUMBER = /~\d+\z/

        class << self
          # What all that share a name have in common.
          def family(name) = name.sub(NUMBER, '')

          def numbered?(name) = name.match?(NUMBER)

          # RSpec's names are places in the file.
          def place?(name) = name.match?(/\A\d+\z/)

          # `describe Policy.new(1)` is called after an object, which is somewhere else in every process.
          def address?(name) = name.match?(ADDRESS)
        end
      end
    end
  end
end
