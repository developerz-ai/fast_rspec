# frozen_string_literal: true

require 'fileutils'
require 'tempfile'

module SimpleCov
  # Replaces a file in one step: whoever reads it meanwhile sees the old one or the new one.
  module AtomicFile
    module_function

    # +content+, or what the block writes to the IO it gets.
    def write(path, content = nil)
      directory = File.dirname(path)
      FileUtils.mkdir_p(directory)
      mode = File.file?(path) ? File.stat(path).mode & 0o777 : 0o666 & ~File.umask
      Tempfile.create('.simplecov-', directory, binmode: true) do |temp|
        content ? temp.write(content) : yield(temp)
        temp.close
        File.chmod(mode, temp.path)
        File.rename(temp.path, path)
      end
    end
  end
end
