# frozen_string_literal: true

module FastRspec
  module Impact
    # Which tests have to run, and why: what a Record says about them, compared with the files as they are now.
    # When in doubt they run.
    class Selection
      # Code that only counts for the tests that load it. The same file may be read in other ways, or have an
      # effect that outlives the process: configuration, a schema, or a template of anything else than a view.
      CODE = %r{\.(?:rb|rake)\z|(?:\A|/)(?:views|components)/.*(?<!\.yml|\.yaml|\.json|\.csv|\.txt|\.sql)\z}
      EVERYBODYS = %r{(?:\A|/)(?:config|db)/}
      # What nobody can need without reading it.
      PROSE = /\.(?:md|markdown|rdoc|adoc)\z/i

      # Reasons that are no file.
      FAILED = :failed
      UNKNOWN = :unknown

      def initialize(record, snapshot, suite)
        @record = record
        @snapshot = snapshot
        @suite = suite
        @outside = {}
        @outlines = {}
        # New ones and those that are gone among them.
        @changed = (record.files.keys | snapshot.digests.keys).reject do |name|
          record.files[name] == snapshot.digests[name] || record.outputs.include?(name)
        end
        # For all at once, before the tests run and somebody edits the files again.
        @causes = record.groups.each_with_object({}.compare_by_identity) { |group, all| all[group] = cause(group) }
      end

      # By the test files that have to run, the reason: the name of a file, or one of the above.
      def reasons
        @reasons ||= begin
          stray = @record.groups.reject { |group| @suite.test?(group.file) }.filter_map { |group| reason(group) }.first
          @suite.files.to_h do |file|
            [file, stray || (known.key?(file) ? known[file].filter_map { |group| reason(group) }.first : UNKNOWN)]
          end.compact
        end
      end

      # Of the files that have to run those that a change is most likely about: it is one to the file, or to what its
      # tests have loaded, read or run. Nobody can tell whether it matters to the others. Empty if that is all of them.
      def nearest
        changed = @changed.to_set
        near = reasons.keys.select do |file|
          changed.include?(file) || known[file]&.any? { |group| changed.intersect?(group.own) }
        end
        near.size < reasons.size ? near : []
      end

      def anything_changed? = @changed.any?

      # The reason for which a group in the record has to run, if any.
      def reason(group) = @causes[group]

      private

      # The groups that these options have had, by file.
      def known = @known ||= @record.groups.select { |group| group.options == @suite.options }.group_by(&:file)

      def cause(group) = group.passed ? @changed.find { |name| affects?(name, group) } : FAILED

      def affects?(name, group)
        return true if group.home.nil? || group.own.include?(name)

        whole = group.home[name]
        return whole || outline_changed?(name) unless whole.nil?

        @outside.fetch(name) { @outside[name] = affects_others?(name) }
      end

      # Whether it does so to groups that ran without loading or reading it, which may be all. They may well look which
      # files there are.
      def affects_others?(name)
        return !@record.files.key?(name) && outline_changed?(name) if test?(name)
        return false if @suite.others?(name)
        return true unless @record.files.key?(name) && @snapshot.digests.key?(name)

        !name.match?(PROSE) && (name.match?(EVERYBODYS) || !name.match?(CODE))
      end

      def test?(name) = @record.files.key?(name) ? @record.tests?(name) : @suite.test?(name)

      # In what the file does when it is loaded. A test file that is new did nothing before, and nothing needs one
      # that is gone.
      def outline_changed?(name)
        @outlines.fetch(name) do
          tests = test?(name)
          source = @snapshot.read(name)
          next @outlines[name] = true unless source || tests

          before, _omitted, required = @record.outlines[name] || Outline.summary('', name, tests: tests)
          now, _omitted, requires = Outline.summary(source.to_s, name, tests: tests)
          @outlines[name] = before != now || !provided?(name, (required | requires) - (required & requires))
        end
      end

      # Whether other test files require the same, so that it is there with or without this one.
      def provided?(name, requires)
        requires.empty? || (requires - @record.outlines.except(name).each_value.flat_map(&:last)).empty?
      end
    end
  end
end
