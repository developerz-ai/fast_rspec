# frozen_string_literal: true

require 'open3'

module FastRspec
  module Impact
    # Makes the next Record of what a run has shown, and of what in the last one still holds.
    class Lesson
      # Stands in for the digest of a file that somebody has edited while the tests ran: some of them saw the
      # one version, some the other.
      EDITED = ''

      # What a project may well keep out of git, and yet not write itself.
      SETTINGS = %r{(?:\A|/)(?:config/|\.env)}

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

      def whole?(name, lines)
        return true if !name.end_with?('.rb') || lines.key?(nil)

        @tests ||= @recording.results.keys.to_set { |group| name_of(group.file) }
        lines.any? && Outline.new(@snapshot.read(name).to_s, name, tests: @tests.include?(name), ran: lines).whole?
      end

      # Of all files that have been there before the tests of some group and do not count as a whole.
      def outlines
        names = @groups.homes.flat_map { |home| home.keys.reject { |name| home[name] } }
        names.uniq.to_h do |name|
          next [name, [EDITED, []]] if moved.include?(name)

          tests = @groups.tests?(name)
          known = @old.outlines[name] if @old.files[name] == @snapshot.digests[name] && @old.tests?(name) == tests
          [name, known || Outline.summary(@snapshot.read(name).to_s, name, tests: tests)]
        end
      end

      # Files that are not now what they were when the run began.
      def moved
        @moved ||= begin
          now = @snapshot.renewed.digests
          (now.keys | @snapshot.digests.keys).reject { |name| now[name] == @snapshot.digests[name] }.to_set
        end
      end

      # What a run writes is no edit, though it is not always easy to tell: the framework says so, or the file
      # has changed while the tests ran and is none of those in git.
      def outputs
        written = @suite.outputs.map { |path| name_of(path) }
        candidates = moved.reject { |name| name.match?(SETTINGS) || @groups.loaded?(name) }
        @old.outputs | written | ignored_by_git(candidates)
      end

      def name_of(path) = File.expand_path(path, @snapshot.root).delete_prefix("#{@snapshot.root}/")

      def ignored_by_git(names)
        return [] if names.empty?

        # Writes and reads at the same time: with thousands of names either pipe may be full.
        ignored, = Open3.capture2('git', '-C', @snapshot.root, 'check-ignore', '-z', '--stdin',
                                  stdin_data: names.join("\0"), err: File::NULL)
        ignored.split("\0")
      rescue Errno::ENOENT
        []
      end
    end
  end
end
