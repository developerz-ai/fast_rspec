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
    class RuntimeLog
      HEADER = '# fast_rspec: seconds, tests, F if any failed and A if it runs alone for so many more runs, ' \
               "file, group; below it its slow tests\n"
      GROUP = /\A(\d{1,7}\.\d+)\t([1-9]\d{0,7})\t(?:-|(?=[FA])(F)?(?:A(\d{1,3}))?)\t([^\t\0]+)\t([^\t]+)\z/
      TEST = /\A\t(\d{1,7}\.\d+)\t([^\t]+)\z/
      UNWRITABLE = /[\t\r\n]/

      # Where nobody may write there will be no log, which is fine and not worth a word every time.
      READ_ONLY = [Errno::EROFS, Errno::EACCES, Errno::EPERM, Errno::ENOTDIR].freeze

      # The timings that a project has in its repository, for machines that have never run it. Made from a
      # log, see Timings, and read like one.
      TIMINGS = '.fast_rspec_timings'

      # `slow` has seconds by the test's name; `apart` is the number of runs, if any, in which the
      # group is still to be kept apart from the others.
      Entry = Struct.new(:seconds, :tests, :failed, :slow, :apart) do
        def average = seconds / tests

        def marks = failed || apart ? "#{'F' if failed}#{"A#{apart}" if apart}" : '-'

        # What a test takes that is not among the slow ones.
        def usual
          rest = tests - slow.size
          rest.positive? ? [(seconds - slow.sum(&:last)) / rest, 0.0].max : average
        end

        # Whether knowing the other would change no plan worth mentioning. Runs then leave the
        # file as it is, and the next one hands out its units in the same order.
        def like?(other)
          return false unless tests == other.tests && marks == other.marks && slow.keys.sort == other.slow.keys.sort

          (seconds - other.seconds).abs <= [seconds * 0.25, 0.01].max
        end
      end

      class << self
        # What a run goes by, and adds to. One part of a divided suite has a file of its own for what it
        # measures, in which nothing is to be left of an earlier plan.
        def default(root = Dir.pwd)
          part = Partition.taken
          return new(in_tmp(root, part.log_name), root: root, base: local(root), anew: part.files, part: part) if part

          local(root)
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

        private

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
      end

      def name = @path ? File.basename(@path) : 'earlier runs'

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

      # These are all the groups the file has now.
      def keep_only(file, names)
        @current_names[file] = names if (logged.fetch(file, {}).keys - names).any?
      end

      def save
        return if @path.nil? || (@fresh.empty? && @current_names.empty?)

        store
      rescue *READ_ONLY => e
        FastRspec.debug { "runtime log not saved: #{e.message}" }
      rescue SystemCallError => e
        Runner.say "runtime log not saved: #{e.message}"
      end

      # Raises if that is not possible.
      def store(header = HEADER)
        @cache ? @cache.make_directory : make_directory
        lock = lock_directory
        @cache&.prune
        text = merged.map { |file, groups| groups.map { |name, entry| lines(file, name, entry) }.join }.join
        write(header + text)
      ensure
        lock&.close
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
         *slow.map { |test, seconds| format("\t%<seconds>.4f\t", seconds: seconds) + "#{test}\n" }].map(&:b).join
      end

      def make_directory
        Dir.mkdir(File.dirname(@path))
      rescue Errno::EEXIST
        nil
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

      # Readers see the old file or the new one, never a part.
      def write(content)
        temporary = "#{@path}.#{Process.pid}"
        File.binwrite(temporary, content)
        File.rename(temporary, @path)
      rescue SystemCallError
        # FileUtils takes longer to load than all of this. Nobody else has a file of this name.
        File.delete(temporary) if File.exist?(temporary) # rubocop:disable Lint/NonAtomicFileOperation
        raise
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

      # Skips what it does not understand, and the slow tests below a group it did not understand.
      def parse(text)
        entry = nil
        text.each_line(chomp: true).with_object({}) do |line, files|
          if !line.valid_encoding? then entry = nil
          elsif (test = line.match(TEST)) then entry&.slow&.store(test[2], test[1].to_f)
          else
            file, name, entry = parse_group(line)
            (files[file] ||= {})[name] = entry if entry
          end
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
