# frozen_string_literal: true

module SimpleCov
  module CLI
    # One .resultset.json out of several, as CI machines that share a suite leave them.
    class Merge < Command
      private

      def define_options(parser)
        parser.on('--output PATH') { |path| @output = path }
        parser.on('--honor-timeout') { @honor_timeout = true }
        parser.on('--dry-run') { @dry_run = true }
        parser.on('-q', '--quiet') { @quiet = true }
      end

      def call(paths)
        raise Failure, 'missing input files' if paths.empty?

        warn_about_shared_names(paths.to_h { |path| [path, command_names(path)] })
        result = merger.merge_results(*paths, ignore_timeout: !@honor_timeout)
        raise Failure, 'no mergeable results in input files' unless result

        output = @output || settings.resultset
        AtomicFile.write(output, JSON.pretty_generate(merger.printable_resultset(result))) unless @dry_run
        say("#{@dry_run ? 'would write' : 'wrote'} #{output}") unless @quiet
        0
      end

      # The library's own merging would pass over a file that it cannot read.
      def command_names(path)
        resultset = JSON.parse(File.read(path, encoding: Encoding::UTF_8))
        return resultset.keys if resultset.is_a?(Hash) && resultset.any?

        raise Failure, "input file #{path.inspect} has no resultset entries"
      rescue Errno::ENOENT
        raise Failure, "input file #{path.inspect} not found"
      rescue SystemCallError => e
        raise Failure, "input file #{path.inspect} cannot be read (#{CLI.first_line(e)})"
      rescue JSON::ParserError => e
        raise Failure, "input file #{path.inspect} isn't valid JSON (#{CLI.first_line(e)})"
      end

      def warn_about_shared_names(names)
        paths_by_name = Hash.new { |paths, name| paths[name] = [] }
        names.each { |path, all| all.each { |name| paths_by_name[name] << path } }
        paths_by_name.each do |name, paths|
          next if paths.one?

          warn("warning — command_name #{name.inspect} appears in #{paths.size} input files (#{paths.join(', ')}); " \
               'entries will be merged')
        end
      end

      def merger
        require 'simplecov'
        ResultMerger
      end
    end
  end
end
