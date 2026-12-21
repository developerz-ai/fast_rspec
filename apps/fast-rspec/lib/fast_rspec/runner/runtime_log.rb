# frozen_string_literal: true

require 'fileutils'

module FastRspec
  module Runner
    # Seconds each unit took last time: `<seconds>\t<id>` lines. An optimisation only, so a
    # missing or damaged log costs scheduling quality and never a run.
    class RuntimeLog
      LINE = /\A(\d+\.\d+)\t(.+)\z/

      # Kept under the project's own tmp/; a project without one does not get a directory from us.
      def self.default(root = Dir.pwd)
        tmp = File.join(root, 'tmp')
        new(File.directory?(tmp) ? File.join(tmp, 'fast_rspec', 'runtime.log') : nil)
      end

      def initialize(path)
        @path = path
        @seconds = load
        @changed = false
      end

      def [](id) = @seconds[id]

      def record(id, seconds)
        @changed = true
        @seconds[id] = seconds
      end

      def save
        return unless @path && @changed

        FileUtils.mkdir_p(File.dirname(@path))
        temporary = "#{@path}.#{Process.pid}"
        File.write(temporary, @seconds.map { |id, seconds| format("%<s>.4f\t%<id>s\n", s: seconds, id: id) }.join)
        File.rename(temporary, @path)
      rescue SystemCallError => e
        warn "fast_rspec: runtime log not saved: #{e.message}"
      end

      private

      def load
        return {} unless @path && File.file?(@path)

        File.foreach(@path, chomp: true).filter_map { |line| line.match(LINE) }.to_h { |m| [m[2], m[1].to_f] }
      end
    end
  end
end
