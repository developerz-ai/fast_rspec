# frozen_string_literal: true

module SimpleCov
  module CLI
    # Removes the directory with the reports.
    class Clean < Command
      private

      def define_options(parser)
        parser.on('--dry-run') { @dry_run = true }
        parser.on('-q', '--quiet') { @quiet = true }
      end

      def call(_arguments)
        directory = settings.coverage_dir
        raise Failure, "removes nothing, as #{settings.config_file} may name another directory" if settings.misread?
        raise Failure, "refusing to remove unsafe coverage directory #{directory.inspect}" if holds_project?(directory)
        return status("#{directory} doesn't exist; nothing to do") unless Dir.exist?(directory)
        return status("would remove #{directory} (#{count(directory)} entries)") if @dry_run

        require 'fileutils'
        FileUtils.remove_entry(directory)
        status("removed #{directory}")
      end

      # Whether what one works on would go with it.
      def holds_project?(directory)
        directory = "#{real(directory).chomp('/')}/"
        project = [Dir.pwd, (File.dirname(settings.config_file) if settings.config_file)].compact
        project.any? { |path| "#{real(path).chomp('/')}/".start_with?(directory) }
      end

      def real(path)
        File.realpath(path)
      rescue SystemCallError
        File.expand_path(path)
      end

      def count(directory)
        paths = Dir.glob('**/*', File::FNM_DOTMATCH, base: directory)
        paths.count { |path| !File.basename(path).match?(/\A\.\.?\z/) }
      end

      def status(message)
        say(message) unless @quiet
        0
      end
    end
  end
end
