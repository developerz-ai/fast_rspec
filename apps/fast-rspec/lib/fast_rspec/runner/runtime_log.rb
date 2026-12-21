# frozen_string_literal: true

require 'fileutils'

module FastRspec
  module Runner
    # Seconds each unit took last time: `<seconds>\t<id>` lines. An optimisation only, so a
    # missing or damaged log costs scheduling quality and never a run.
    class RuntimeLog
      # Renamed and deleted units would otherwise pile up for the life of the project.
      LIMIT = 20_000
      LINE = /\A(\d+\.\d+)\t(.+)\z/

      # Kept under the project's own tmp/; a project without one does not get a directory from us.
      def self.default(root = Dir.pwd)
        tmp = File.join(root, 'tmp')
        new(File.directory?(tmp) ? File.join(tmp, 'fast_rspec', 'runtime.log') : nil)
      end

      def initialize(path)
        @path = path
        @fresh = {}
      end

      def [](id) = @fresh[id] || logged[id]

      def record(id, seconds)
        @fresh[id] = seconds
      end

      def save
        return if @path.nil? || @fresh.empty?

        FileUtils.mkdir_p(File.dirname(@path))
        temporary = "#{@path}.#{Process.pid}"
        oldest_first = logged.except(*@fresh.keys).merge(@fresh)
        lines = oldest_first.to_a.last(LIMIT).map { |id, s| format("%<s>.4f\t%<id>s\n", s: s, id: id) }
        File.write(temporary, lines.join)
        File.rename(temporary, @path)
      rescue SystemCallError, EncodingError => e
        warn "fast_rspec: runtime log not saved: #{e.message}"
      end

      private

      def logged = @logged ||= load

      def load
        return {} unless @path && File.file?(@path)

        # `:-` keeps Ruby from transcoding, which would raise on a damaged row before we can skip it.
        rows = File.foreach(@path, chomp: true, encoding: 'UTF-8:-').filter_map do |line|
          line.valid_encoding? && line.match(LINE)
        end
        rows.to_h { |row| [row[2], row[1].to_f] }
      rescue SystemCallError => e
        warn "fast_rspec: runtime log not read: #{e.message}"
        {}
      end
    end
  end
end
