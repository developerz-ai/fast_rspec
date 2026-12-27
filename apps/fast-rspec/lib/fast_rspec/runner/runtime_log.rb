# frozen_string_literal: true

module FastRspec
  module Runner
    # What is known from earlier runs about each group of tests: how long all of it took, whether
    # something in it failed, whether it gets along with others, and which of its tests are slow, if
    # it is large enough to be divided some day. By group, because how groups are cut into units is
    # different every time. An optimisation only, so a missing or damaged log costs scheduling
    # quality and never a run.
    #
    # A group is a line, `seconds tests marks file name` between tabs; its slow tests are the
    # indented lines after it, `seconds name`. The marks are `F` if any failed and `A3` if the group
    # is to run apart from the others for 3 more runs, `A0` once it has, or else a dash.
    #
    # Below them is what only `fast_rspec report` has a use for, in indented lines that begin with a word: see Whole,
    # Clashes and `first_run`. Versions before 1.2 skip these, and so does this one if it does not know the word.
    class RuntimeLog
      HEADER = '# fast_rspec: seconds, tests, F if any failed and A if it runs alone for so many more runs, ' \
               "file, group; below it its slow tests, and how it was divided or clashed\n"
      GROUP = /\A(\d{1,7}\.\d+)\t([1-9]\d{0,7})\t(?:-|(?=[FA])(F)?(?:A(\d{1,3}))?)\t([^\t\0]+)\t([^\t]+)\z/
      TEST = /\A\t(\d{1,7}\.\d+)\t([^\t]+)\z/
      WHOLE = /\A\twhole\t(\d{1,7}\.\d+)\t(\d{1,8})\z/
      FIRST_RUN = "\tfirst run"
      CLASHED = /\A\tclashed\t(\d{1,8})\t(\d{1,8})\t([^\t]*)\z/
      UNWRITABLE = /[\t\r\n]/

      # Where nobody may write there will be no log, which is fine and not worth a word every time.
      READ_ONLY = [Errno::EROFS, Errno::EACCES, Errno::EPERM, Errno::ENOTDIR].freeze

      # The timings that a project has in its repository, for machines that have never run it. Made from a
      # log, see Timings, and read like one.
      TIMINGS = '.fast_rspec_timings'

      # The seconds and the number of tests that stayed together when a group that takes longer than a worker's share
      # was to be divided. No tests if it came apart.
      Whole = Struct.new(:seconds, :tests)

      # How often a group has failed and then passed alone: with others beside it, and when it was kept apart from
      # them. `failure` is a line on how it failed the last time.
      Clashes = Struct.new(:beside, :apart, :failure)

      # `slow` has seconds by the test's name; `apart` is the number of runs, if any, in which the
      # group is still to be kept apart from the others. `whole` is nil if it was never to be divided.
      # `first_run` is for Ledger::SETUP: that run knew nothing of its groups.
      Entry = Struct.new(:seconds, :tests, :failed, :slow, :apart, :whole, :clashes, :first_run) do
        def average = seconds / tests

        def marks = failed || apart ? "#{'F' if failed}#{"A#{apart}" if apart}" : '-'

        # What a test takes that is not among the slow ones.
        def usual
          rest = tests - slow.size
          rest.positive? ? [(seconds - slow.sum(&:last)) / rest, 0.0].max : average
        end

        # What is the same or not, however little it may be.
        def known = [tests, marks, slow.keys.sort, whole&.tests, clashes, first_run]

        # Whether knowing the other would change no plan worth mentioning. Runs then leave the
        # file as it is, and the next one hands out its units in the same order.
        def like?(other)
          return false unless known == other.known

          (seconds - other.seconds).abs <= [seconds * 0.25, 0.01].max
        end
      end

      class << self
        # What a run goes by, and adds to.
        def default(root = Dir.pwd) = Partition.taken&.log(root) || local(root)

        # One part of a divided suite has a file of its own for what it measures, in which nothing is to be left of
        # an earlier plan.
        def of_part(part, root)
          new(in_tmp(root, part.log_name), root: root, base: local(root), anew: part.files, part: part)
        end

        # Of this machine's runs. A project without a tmp/ does not get a directory from us.
        def local(root = Dir.pwd)
          path = in_tmp(root, 'runtime.log')
          cache = UserCache.new(root) unless path
          new(path || cache.path, root: root, base: timings(root), cache: cache)
        end

        # What machines that divide the suite among them go by. It has to be the same for all of them, or some
        # tests would run on none. So it is what comes with the code, or nothing: one of them may have run the
        # suite before, or have a tmp/ from a cache.
        def shared(root = Dir.pwd) = timings(root) || new(nil, root: root)

        # Readers see the old file or the new one, never a part. Where others can write to the directory as well,
        # somebody may have put a link in the way, which is not followed.
        def replace_file(path, content)
          temporary = "#{path}.#{Process.pid}"
          delete(temporary) # left by a process that had the same number
          # In binary mode, or Ruby converts what it writes once Rails has set Encoding.default_internal.
          File.open(temporary, File::WRONLY | File::CREAT | File::EXCL, binmode: true) { |file| file.write(content) }
          File.rename(temporary, path)
        rescue SystemCallError
          delete(temporary)
          raise
        end

        private

        # FileUtils takes longer to load than all of this.
        def delete(path)
          File.delete(path)
        rescue Errno::ENOENT
          nil
        end

        def timings(root)
          path = File.join(root, TIMINGS)
          new(path, root: root) if File.file?(path)
        end

        def in_tmp(root, name)
          tmp = File.join(root, 'tmp')
          File.join(tmp, 'fast_rspec', name) if File.directory?(tmp)
        end
      end

      # The Partition whose log this is, if any.
      attr_reader :part

      # Files are relative to `root`. `base` is another log, for groups that this one does not know. `anew` has
      # files of which nothing that is in there is to be read or kept.
      def initialize(path, root: Dir.pwd, base: nil, anew: [], cache: nil, part: nil)
        @path = path
        @root = root
        @base = base
        @anew = anew
        @cache = cache
        @part = part
        @fresh = {}
        @current_names = {}
        @left_out = {}
      end

      attr_reader :path

      def name = @path ? File.basename(@path) : 'earlier runs'

      # Where something else that runs have learned is kept: next to it. Nil if there is no place.
      def beside(name)
        return unless @path

        @cache ? "#{@path.delete_suffix('.log')}.#{name}" : File.join(File.dirname(@path), name)
      end

      # Whether this run has put into it what there was to know.
      def saved? = @saved ? true : false

      # Whether another run will find what this one records.
      def kept? = !@path.nil? && @part.nil?

      # The Entry of a group, or nil. A group is anything with a `file` and a `name`.
      def [](group) = own(group) || @base&.[](group)

      # The same, but only if it is in this log itself.
      def own(group) = @fresh.dig(group.file, group.name) || logged.dig(group.file, group.name)

      # Whether there is not a single measurement, of whatever group.
      def empty?
        [logged, @fresh].all? { |files| files.each_key.all?(Ledger::SETUP.file) } && (@base.nil? || @base.empty?)
      end

      # Seconds and number of tests by directory with all that is below it, of all that is known. For runs with
      # new groups only, as it goes through everything.
      def directories
        @directories ||= begin
          sums = @base ? @base.directories.transform_values(&:dup) : {}
          entries_by_directory.each do |directory, entries|
            seconds = entries.sum(&:seconds)
            tests = entries.sum(&:tests)
            with_those_above(directory) do |path|
              sum = sums[path] ||= [0.0, 0]
              sum[0] += seconds
              sum[1] += tests
            end
          end
          sums
        end
      end

      # The Entry by the Group, for all there are.
      def to_h
        logged.each_with_object({}) do |(file, groups), all|
          groups.each { |name, entry| all[Group.new(file, name)] = entry }
        end
      end

      def record(group, entry)
        replace(group, entry) unless own(group)&.like?(entry)
      end

      def replace(group, entry)
        (@fresh[group.file] ||= {})[group.name] = entry
      end

      # Whether something in the group failed, if that is all there is to say. Nil if it was known, or is nobody's
      # business: the log of a part of the suite is for its times only.
      def mark(group, failed:)
        return if @part

        entry = self[group]&.dup || Entry.new(0.0, 1, false, {})
        return if entry.failed == failed

        entry.failed = failed
        replace(group, entry)
      end

      # By file the names of all groups there are now, for a run that leaves out some of them.
      attr_accessor :left_out

      # These are all the groups the file has now, but for those.
      def keep_only(file, names)
        names |= @left_out.fetch(file, [])
        @current_names[file] = names if (logged.fetch(file, {}).keys - names).any?
      end

      def save
        @saved = true
        return if @path.nil? || (@fresh.empty? && @current_names.empty?)

        store
      rescue *READ_ONLY => e
        FastRspec.debug { "runtime log not saved: #{e.message}" }
      rescue SystemCallError => e
        Runner.say "runtime log not saved: #{e.message}"
      end

      # Raises if that is not possible.
      def store(header = HEADER)
        make_directory
        lock = lock_directory
        @cache&.prune
        text = merged.map { |file, groups| groups.map { |name, entry| lines(file, name, entry) }.join }.join
        self.class.replace_file(@path, header + text)
      ensure
        lock&.close
      end

      def make_directory
        return @cache.make_directory if @cache

        Dir.mkdir(File.dirname(@path))
      rescue Errno::EEXIST
        nil
      end

      private

      def entries_by_directory
        files = [*logged, *@fresh].reject { |file, _| file == Ledger::SETUP.file }
        files.group_by { |file, _| File.dirname(file) }
             .transform_values { |of_directory| of_directory.flat_map { |_, groups| groups.values } }
      end

      def with_those_above(directory)
        loop do
          yield directory
          parent = File.dirname(directory)
          break if parent == directory

          directory = parent
        end
      end

      def logged = @logged ||= load

      # Onto what is in the file by now: another run may have finished since it was first read.
      def merged
        files = load
        @current_names.each { |file, names| files[file] = files.fetch(file, {}).slice(*names) }
        @fresh.each { |file, groups| (files[file] ||= {}).merge!(groups) }
        files.select { |file, _groups| File.exist?(File.absolute_path(file, @root)) }
             .sort.to_h { |file, groups| [file, groups.sort] }
      end

      def lines(file, name, entry)
        return if [file, name].any?(UNWRITABLE)

        slow = entry.slow.reject { |test, _seconds| test.match?(UNWRITABLE) }.sort
        numbers = format("%<seconds>.4f\t%<tests>d\t", **entry.to_h)
        ["#{numbers}#{entry.marks}\t#{file}\t#{name}\n",
         *slow.map { |test, seconds| format("\t%<seconds>.4f\t", seconds: seconds) + "#{test}\n" },
         *remarks(entry)].map(&:b).join
      end

      def remarks(entry)
        [(format("\twhole\t%<seconds>.4f\t%<tests>d\n", **entry.whole.to_h) if entry.whole),
         ("\tclashed\t#{entry.clashes.to_a.join("\t")}\n" if entry.clashes),
         ("#{FIRST_RUN}\n" if entry.first_run)].compact
      end

      # Another run that ends now has to wait, or what the first of them adds would be lost when the second
      # writes. Some network drives have no locks, and NFS none for directories. There that is a risk to take: the
      # file is whole all the same, and the next run measures again.
      def lock_directory
        directory = File.open(File.dirname(@path)) # rubocop:disable Style/FileOpen -- `save` closes it
        directory.flock(File::LOCK_EX)
        directory
      rescue SystemCallError, NotImplementedError => e
        FastRspec.debug { "runtime log not locked: #{e.message}" }
        directory
      end

      def load
        return {} unless @path && File.file?(@path)

        # Read as bytes: with an internal encoding set, reading text raises on a damaged row before
        # it can be skipped.
        text = File.binread(@path).force_encoding(Encoding::UTF_8)
        parse(text).except(*@anew)
      rescue SystemCallError => e
        Runner.say "runtime log not read: #{e.message}"
        {}
      end

      # Skips what it does not understand, and what is below a group it did not understand.
      def parse(text)
        entry = nil
        text.each_line(chomp: true).with_object({}) do |line, files|
          if !line.valid_encoding? then entry = nil
          elsif line.start_with?("\t") then add_detail(entry, line) if entry
          else
            file, name, entry = parse_group(line)
            (files[file] ||= {})[name] = entry if entry
          end
        end
      end

      def add_detail(entry, line)
        if (test = line.match(TEST)) then entry.slow[test[2]] = test[1].to_f
        elsif line == FIRST_RUN then entry.first_run = true
        elsif (whole = line.match(WHOLE)) then entry.whole = Whole.new(whole[1].to_f, whole[2].to_i)
        elsif (clashed = line.match(CLASHED))
          entry.clashes = Clashes.new(clashed[1].to_i, clashed[2].to_i, clashed[3])
        end
      end

      def parse_group(line)
        group = line.match(GROUP)
        return unless group

        seconds, tests, failed, apart, file, name = group.captures
        [file, name, Entry.new(seconds.to_f, tests.to_i, !failed.nil?, {}, apart&.to_i)]
      end
    end
  end
end
