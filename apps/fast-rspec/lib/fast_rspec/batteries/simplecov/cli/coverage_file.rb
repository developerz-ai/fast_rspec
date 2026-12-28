# frozen_string_literal: true

module SimpleCov
  module CLI
    # A coverage.json. Whatever is wrong with one ends the command with a line that names it.
    class CoverageFile
      attr_reader :path

      def initialize(path)
        @path = path
      end

      def document = @document ||= parse(read)

      # What the report has on each file.
      def files
        files = document.fetch('coverage', {})
        files.is_a?(Hash) ? files : invalid('"coverage" must be an object')
      end

      # [name, entry] of a file, by its path or by an end of it that no other file has.
      def find(file)
        full = File.expand_path(file, CLI.utf8(Dir.pwd))
        name = [full, file].find { |path| files.key?(path) } || only(ending_in(file), file)
        [name, files[name].is_a?(Hash) ? files[name] : invalid("entry for #{file} must be an object")]
      end

      def invalid(reason)
        raise Failure, "input file #{path.inspect} isn't valid JSON (#{reason})"
      end

      private

      def read
        File.read(path, encoding: Encoding::UTF_8)
      rescue Errno::ENOENT
        raise Failure, "#{path} not found"
      rescue SystemCallError => e
        raise Failure, "cannot read #{path.inspect} (#{CLI.first_line(e)})"
      end

      def parse(content)
        invalid('input is not valid UTF-8') unless content.valid_encoding?
        document = JSON.parse(content)
        document.is_a?(Hash) ? document : invalid('top-level value must be an object')
      rescue JSON::ParserError => e
        invalid(CLI.first_line(e))
      end

      def ending_in(file) = files.keys.select { |name| name.end_with?("/#{file}") }

      def only(names, file)
        return names.first if names.one?
        raise Failure, "no entry for #{file} in #{path}" if names.empty?

        raise Failure, "#{file} matches #{names.size} files in #{path}: #{names.sort.join(', ')} " \
                       '(use a longer path to pick one)'
      end
    end
  end
end
