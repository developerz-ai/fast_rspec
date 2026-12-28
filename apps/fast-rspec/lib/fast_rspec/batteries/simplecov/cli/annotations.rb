# frozen_string_literal: true

module SimpleCov
  module CLI
    # What never ran, in the form that a CI system shows beside the code: one annotation for lines that follow on each
    # other.
    class Annotations
      Annotation = Struct.new(:path, :from, :to, :criterion) do
        def message = MESSAGES.fetch(criterion)

        # For systems that point at one line.
        def message_with_lines = from == to ? message : "#{message} (lines #{lines})"
        def lines = from == to ? from.to_s : "#{from}-#{to}"
      end
      private_constant :Annotation

      MESSAGES = { line: 'Not covered by tests', branch: 'Branch not covered by tests',
                   method: 'Method not covered by tests' }.freeze
      KINDS = { 'github' => :github, 'gitlab' => :gitlab, 'rdjson' => :rdjson, 'azure' => :azure,
                'teamcity' => :teamcity, 'buildkite' => :buildkite }.freeze

      GITHUB_ESCAPES = { '%' => '%25', "\r" => '%0D', "\n" => '%0A', ':' => '%3A', ',' => '%2C' }.freeze
      AZURE_ESCAPES = { '%' => '%AZP25', "\r" => '%0D', "\n" => '%0A', ';' => '%3B', ']' => '%5D' }.freeze
      TEAMCITY_ESCAPES = { '|' => '||', "'" => "|'", '[' => '|[', ']' => '|]', "\r" => '|r', "\n" => '|n' }.freeze
      TEAMCITY_TYPES = { line: 'Lines the tests never executed', branch: 'Branches the tests never took',
                         method: 'Methods the tests never called' }.freeze
      private_constant :MESSAGES, :KINDS, :GITHUB_ESCAPES, :AZURE_ESCAPES, :TEAMCITY_ESCAPES, :TEAMCITY_TYPES

      def self.check(kind, json:)
        unless KINDS.key?(kind)
          *others, last = KINDS.keys
          raise Failure, "unknown --annotate #{kind.inspect} (expected #{others.join(', ')}, or #{last})"
        end
        raise Failure, 'cannot combine --annotate with --json' if json
      end

      def initialize
        @annotations = []
      end

      def add(path, criterion, lines)
        Ranges.of(lines).each { |range| @annotations << Annotation.new(path, range.first, range.last, criterion) }
      end

      def print(stdout, kind)
        lines = send(KINDS.fetch(kind))
        stdout.puts(lines) unless lines.empty?
      end

      private

      def github
        @annotations.map do |annotation|
          "::warning file=#{escape(annotation.path, GITHUB_ESCAPES)},line=#{annotation.from}," \
            "endLine=#{annotation.to}::#{annotation.message}"
        end
      end

      def azure
        @annotations.map do |annotation|
          "##vso[task.logissue type=warning;sourcepath=#{escape(annotation.path, AZURE_ESCAPES)};" \
            "linenumber=#{annotation.from}]#{annotation.message_with_lines}"
        end
      end

      # Its Code Quality report.
      def gitlab
        require 'digest'
        JSON.pretty_generate(@annotations.map do |annotation|
          id = "#{annotation.path}:#{annotation.from}-#{annotation.to}:#{annotation.criterion}"
          { description: annotation.message, check_name: 'coverage', fingerprint: Digest::SHA256.hexdigest(id),
            severity: 'minor',
            location: { path: annotation.path, lines: { begin: annotation.from, end: annotation.to } } }
        end)
      end

      # The format of reviewdog.
      def rdjson
        JSON.pretty_generate(
          source: { name: 'simplecov', url: 'https://github.com/simplecov-ruby/simplecov' }, severity: 'WARNING',
          diagnostics: @annotations.map do |annotation|
            range = { start: { line: annotation.from }, end: { line: annotation.to } }
            { message: annotation.message, location: { path: annotation.path, range: range },
              severity: 'WARNING', code: { value: annotation.criterion } }
          end
        )
      end

      def teamcity
        by_criterion.flat_map do |criterion, annotations|
          type = "simplecov.#{criterion}"
          ["##teamcity[inspectionType id='#{type}' name='#{MESSAGES[criterion]}' " \
           "description='#{TEAMCITY_TYPES[criterion]}' category='Code coverage']",
           *annotations.map do |annotation|
             "##teamcity[inspection typeId='#{type}' message='#{annotation.message_with_lines}' " \
               "file='#{escape(annotation.path, TEAMCITY_ESCAPES)}' line='#{annotation.from}' SEVERITY='WARNING']"
           end]
        end
      end

      # Markdown.
      def buildkite
        by_criterion.map do |criterion, annotations|
          ["#### #{MESSAGES[criterion]}", *annotations.map { |one| "- `#{one.path}:#{one.lines}`" }].join("\n")
        end.join("\n\n")
      end

      def by_criterion = @annotations.group_by(&:criterion)

      def escape(path, escapes) = path.gsub(Regexp.union(escapes.keys), escapes)
    end
  end
end
