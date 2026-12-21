# frozen_string_literal: true

require 'fast_rspec/rspec/support/ruby_features'

module RSpec
  module Support
    # `mkdir -p` without loading fileutils, which would hide a missing require in user code.
    class DirectoryMaker
      class << self
        def mkdir_p(path)
          missing = []
          until File.directory?(path)
            missing << path
            parent = File.dirname(path)
            break if parent == path

            path = parent
          end
          missing.reverse_each { |dir| make(dir) }
        end

        private

        def make(dir)
          Dir.mkdir(dir)
        rescue Errno::EEXIST
          raise unless File.directory?(dir)
        rescue Errno::ENOTDIR => e
          raise Errno::EEXIST, e.message
        end
      end
    end
  end
end
