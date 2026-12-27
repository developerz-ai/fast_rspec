# frozen_string_literal: true

module FastRspec
  module Impact
    # Makes the next Record of what a run has shown, and of what in the last one still holds.
    class Lesson
      # Stands in for the digest of a file that somebody has edited while the tests ran: of those that needed it some
      # saw the one version, some the other. For those that did not its outline counts, which is that of the first one.
      EDITED = ''

      # The Choice is there if it was made among classes rather than files.
      def initialize(recording, selection, record, snapshot, suite, choice = nil)
        @recording = recording
        @selection = selection
        @old = record
        @snapshot = snapshot
        @suite = suite
        @choice = choice if choice&.made?
      end

      def record
        groups = new_groups
        @groups = Record.new(groups: groups + old_groups(groups))
        outputs = self.outputs
        files = @snapshot.digests.except(*outputs)
        files.each_key { |name| files[name] = EDITED if moved.include?(name) }
        Record.new(files: files, outlines: outlines, outputs: outputs, groups: @groups.groups)
      end

      private

      def new_groups
        groups = @recording.results.map do |group, (reports, passed)|
          new_group(name_of(group.file), group.name, reports, passed)
        end
        groups + files_without_tests(groups)
      end

      def new_group(file, name, reports, passed)
        own = Set[file, *reports.flat_map(&:files)]
        own.merge(known[[file, name]]&.own.to_a) unless passed
        tests = @choice&.tests_of(file, name)
        Record::Group.new(file, name, @suite.options, (home unless reports.any?(&:programs?)), own,
                          passed && !cut?(file, name, tests), tests)
      end

      # What a group has needed before counts, too, as long as it fails. With a syntax error in one of these files it
      # could not load it this time. If it is forgotten, nobody knows what the file is for once it is mended, and
      # everything would run.
      def known = @known ||= @old.groups.to_h { |group| [[group.file, group.name], group] }

      # With some of the files only, a class may be without tests that others add to it. These have not run.
      def cut?(file, name, tests)
        before = known[[file, name]]&.tests
        !@suite.whole? && !before.nil? && before != tests
      end

      # With its file, or it is not among the classes though all files have been loaded.
      def gone?(group)
        return true unless File.exist?(File.expand_path(group.file, @snapshot.root))

        @choice && @suite.whole? && !group.name.empty? && @choice.tests_of(group.file, group.name).nil?
      end

      def files_without_tests(groups)
        return [] unless @recording.complete?

        (@selection.reasons.keys - groups.map(&:file)).map do |file|
          Record::Group.new(file, '', @suite.options, home, Set[file], true)
        end
      end

      # A group whose file has run is there again, or gone. One that should have run and did not, as nobody has asked
      # for its file, still has to pass.
      def old_groups(groups)
        ran = groups.to_set { |group| [group.file, group.name] }
        @old.groups.filter_map do |group|
          next if ran.include?([group.file, group.name]) || @selection.reasons.key?(group.file) || gone?(group)
          next group unless @selection.reason(group)

          group.dup.tap { |other| other.passed = false }
        end
      end

      # The files there were before the tests, and whether more of them counts than what they do when loaded.
      def home = @home ||= @recording.trace.home.to_h { |name, lines| [name, whole?(name, lines)] }

      # If one of its methods has run that early, whatever was loaded then may depend on what is in there.
      def whole?(name, lines)
        return true if !name.end_with?('.rb') || lines.key?(nil)

        _digest, omitted, = outline(name)
        omitted.nil? || omitted.any? { |line| lines.key?(line) }
      end

      # Of all Ruby files that have been there before the tests of some group.
      def outlines
        names = @groups.homes.flat_map(&:keys).uniq.select { |name| name.end_with?('.rb') }
        names.to_h { |name| [name, outline(name)] }
      end

      def outline(name)
        @outlines ||= {}
        @outlines[name] ||=
          if moved.include?(name) && !@snapshot.kept?(name)
            [EDITED, nil, []]
          else
            known_outline(name) || Outline.summary(@snapshot.read(name).to_s, name, tests: tests?(name))
          end
      end

      # Those of a large application take seconds.
      def known_outline(name)
        @old.outlines[name] if @old.files[name] == @snapshot.digests[name] && @old.tests?(name) == tests?(name)
      end

      # Whether there are tests in the file: by this run or, if it was left out, by the last one.
      def tests?(name)
        @tests ||= @recording.results.keys.to_set { |group| name_of(group.file) }
        @tests.include?(name) || (@old.tests?(name) && !@selection.reasons.key?(name))
      end

      # Files that are not now what they were when the run began.
      def moved
        @moved ||= begin
          now = @snapshot.renewed.digests
          (now.keys | @snapshot.digests.keys).reject { |name| now[name] == @snapshot.digests[name] }.to_set
        end
      end

      # The framework says so, or it looks like it.
      def outputs
        written = @suite.outputs.map { |path| name_of(path) }
        @old.outputs | written | Outputs.among(moved, [@groups], @snapshot.root)
      end

      def name_of(path) = File.expand_path(path, @snapshot.root).delete_prefix("#{@snapshot.root}/")
    end
  end
end
