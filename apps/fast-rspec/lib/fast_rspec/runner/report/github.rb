# frozen_string_literal: true

module FastRspec
  module Runner
    class Report
      # For a step of GitHub Actions after the tests: Markdown for the summary of the job, and annotations, which
      # GitHub shows at the line and on top of the run. What the tests have printed stays as it is.
      class Github
        SUMMARY = 'GITHUB_STEP_SUMMARY'

        # GitHub shows no more annotations of one kind that come from one step.
        ANNOTATIONS = 10

        # So many failures with all of their message.
        MOST = 20

        # What would end a workflow command, or one of its properties.
        MESSAGE = { '%' => '%25', "\r" => '%0D', "\n" => '%0A' }.freeze
        PROPERTY = { **MESSAGE, ':' => '%3A', ',' => '%2C' }.freeze

        def initialize(suites, root:, out:, env:)
          @suites = suites
          @root = root
          @out = out
          @env = env
        end

        # Returns the exit code. That tests have failed is not for this step to say once more. The hint is for whoever
        # reads the summary for another reason.
        def write(hint = nil)
          path = @env.fetch(SUMMARY, '')
          if path.empty?
            Runner.say "--github is for a step of GitHub Actions, where #{SUMMARY} names a file"
            return 1
          end

          annotate
          text = @suites.flat_map { |suite| markdown(suite) }
          File.write(path, "#{[*text, *hint].join("\n\n")}\n\n", mode: 'a') if text.any?
          0
        end

        private

        def annotate
          failed = @suites.flat_map { |suite| suite[:failed] }
          failed.first(ANNOTATIONS).each { |test| command('error', test, test[:message] || 'failed') }
          clashes = @suites.flat_map { |suite| suite[:clashes] }
          clashes.first(ANNOTATIONS).each do |clash|
            command('warning', clash, "Failed, and passed when run again, alone. #{Phrases.clash(clash)}")
          end
        end

        def command(kind, item, message)
          file = in_repository(item[:file]) if item[:file]
          properties = { file: file, line: item[:line], title: item[:name] }.compact
          properties = properties.map { |name, value| "#{name}=#{value.to_s.gsub(/[%\r\n:,]/, PROPERTY)}" }.join(',')
          @out.puts "::#{kind} #{properties}::#{message.gsub(/[%\r\n]/, MESSAGE)}"
        end

        # The project may be in a directory of the repository.
        def in_repository(file)
          File.join(@root, file).delete_prefix("#{@env.fetch('GITHUB_WORKSPACE', @root)}/")
        end

        def markdown(suite)
          clashes = suite[:clashes].map { |clash| Phrases.clash(clash) }
          [*failures(suite), *list('Failed, and passed when run again, alone', clashes),
           *list('What holds up the next run', Phrases.limits(suite))]
        end

        def failures(suite)
          failed = suite[:failed]
          return [] if failed.empty?

          shown = failed.first(MOST)
          title = "### #{Phrases.title(suite)}: #{Phrases.count([suite[:failures], failed.size].max, 'failure')}"
          title += ", the first #{MOST} of them" if failed.size > MOST
          again = shown.filter_map { |test| test[:run] }.uniq
          [title, *shown.map { |test| fence([Phrases.failure(test), test[:message]].compact.join("\n"), 'text') },
           *(["To repeat #{again.one? ? 'it' : 'them'} in a checkout:", fence(again.join("\n"), 'sh')] if again.any?)]
        end

        def list(title, items)
          items.empty? ? [] : ["### #{title}", items.map { |text| "- #{escape(text)}" }.join("\n")]
        end

        # Longer than any that is in the text.
        def fence(text, language)
          marks = '`' * [3, *text.scan(/`+/).map { |found| found.size + 1 }].max
          "#{marks}#{language}\n#{text}\n#{marks}"
        end

        def escape(text) = text.gsub(/[\\`*_\[\]<>&#|~]/) { |mark| "\\#{mark}" }
      end
    end
  end
end
