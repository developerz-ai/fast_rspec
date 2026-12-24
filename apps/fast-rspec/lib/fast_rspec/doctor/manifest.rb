# frozen_string_literal: true

module FastRspec
  class Doctor
    # The Gemfile or the gemspec of the project, and edits of it. Each is checked, before it is written, against what
    # Bundler or RubyGems reads from the result: just the gems that were to change have done so.
    class Manifest
      attr_reader :file, :lines

      def initialize(project, file)
        @project = project
        @file = file
        @source = Source.new(project, file)
        @lines = GemLines.new(@source, self.class::CALL)
      end

      def for_older_rubies? = false

      # Returns the source with the changes. `add` has the names of new gems, each with the options of GemEditor#add.
      # Raises Source::Kept if one of them is not certain.
      def edit(remove: [], unrequire: [], add: {})
        obstacle = @lines.obstacle([GemChanges::OURS, *REPLACED, *add.keys])
        raise Source::Kept, obstacle if obstacle

        before = declared(@source.text)
        editor = GemEditor.new(@source, self.class::CALL)
        add.each { |gem, options| editor.add(gem, **options) }
        remove.each { |gem| editor.remove(gem) }
        unrequire.each { |gem| editor.unrequire(gem) }
        check(expected(before, remove, unrequire, add))
        @source
      end

      private

      def check(expected)
        raise Source::Kept, 'Ruby could not parse the result' unless @source.parses?
        return if declared(@source.text).sort_by(&:inspect) == expected.sort_by(&:inspect)

        raise Source::Kept, 'the result would not be what is needed'
      end

      def expected(before, remove, unrequire, add)
        left = before.reject { |gem| remove.include?(gem[:name]) }
        left = left.map { |gem| unrequire.include?(gem[:name]) ? { **gem, require: [] } : gem }
        left + add.map { |gem, options| declaration(gem, **options) }
      end

      def declared(text)
        read(text)
      rescue StandardError, ScriptError => e
        raise Source::Kept, "it cannot be read: #{e.message.lines.first&.strip}"
      end
    end
  end
end
