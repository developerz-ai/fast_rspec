# frozen_string_literal: true

module FastRspec
  module Runner
    class Partition
      # The test classes and top-level groups that failed when they last ran, by this machine's log. The frontends
      # take it for a part of the suite, so it is their whole groups that run, and the log learns how they fare.
      class Failures
        # Or a failure that somebody has just seen would be denied.
        NO_LOG = 'Runs with a single worker, as with -n 1, are not in there'
        private_constant :NO_LOG

        def initialize(root = Dir.pwd)
          @root = root
          @log = RuntimeLog.local(root)
          @entries = @log.to_h.except(Ledger::SETUP)
          @groups = @entries.select { |group, entry| entry.failed && File.exist?(path(group.file)) }.keys
        end

        # Whether there has not been a run that left anything.
        def unknown? = @entries.empty?

        # The framework and the arguments for those that have a failure among the files they were asked for.
        def narrow(suites)
          suites.filter_map do |suite|
            files = files().map { |file| name(file) }.select { |file| suite.runs?(file) }
            files &= suite.files if suite.by_file? && !suite.whole?
            (@chosen ||= []).concat(files)
            [suite.framework, arguments(suite, files)] if files.any?
          end
        end

        # Of what `narrow` has found, for people.
        def summary
          place = @log.path && name(@log.path)
          return 'there is no place here for a log that would know' unless place
          return "nothing is known of an earlier run, as there is nothing in #{place}. #{NO_LOG}" if unknown?
          return "nothing to run, as by #{place} nothing failed the last time it ran. #{NO_LOG}" if @groups.empty?
          return "nothing to run, as by #{place} it is others that failed: #{files.join(', ')}" if @chosen.empty?

          count = @groups.count { |group| @chosen.include?(name(group.file)) }
          "#{count} test #{count == 1 ? 'class or group' : 'classes or groups'} in #{@chosen.join(', ')}"
        end

        # See Partition for what the rest is for.
        def files = @groups.map(&:file).uniq
        def log(_root) = @log
        def measured? = @log.saved?
        def divided? = false

        # Whole groups, each with nil for its tests. The block returns an item's Group and the names of its tests.
        def select(items, **)
          groups = items.map { |item| yield(item).first }
          names = groups.group_by(&:file).transform_values { |of_file| of_file.map(&:name) }
          failed = of_this_suite(groups)
          @log.left_out = nothing_in(failed).merge(names)
          again = again(groups, *failed.partition { |group| sure?(group, names.fetch(group.file, [])) })
          items.zip(groups).filter_map { |item, group| [item, nil] if again.include?(group) }
        end

        private

        # Of the groups that failed some are surely known by their names, and others not. Such a one may be any that
        # is in the same file or has the same name or, if there is none, any that the log does not know.
        def again(groups, sure, unsure)
          similar = unsure.map { |failed| groups.select { |group| like?(failed, group) } }
          lost = similar.any?(&:empty?)
          [*sure, *similar.flatten(1), *(groups.reject { |group| @entries.key?(group) } if lost)].to_set
        end

        # A class of Minitest's may be spread over several files, and is filed under one of them. So all that were asked
        # for are loaded, as in the run that it failed in, and those that `rails test` leaves out by itself.
        def arguments(suite, files)
          return suite.narrowed(files) if suite.by_file?
          return suite.arguments unless suite.whole?

          more = files.select { |file| suite.test_file?(file) } - suite.files
          more.empty? ? suite.arguments : suite.narrowed(suite.files + more)
        end

        # The log has the failures of both frameworks.
        def of_this_suite(groups)
          return [] if groups.empty?

          specs = CLI.spec?(groups.first.file)
          @groups.select { |group| CLI.spec?(group.file) == specs }
        end

        # Whether the group that is called so now is the one that has failed.
        def sure?(group, names)
          return false if !names.include?(group.name) || edited?(group.file) || Names.address?(group.name)
          return names.sort == logged(group.file) if Names.place?(group.name)

          family = Names.family(group.name)
          names.one? { |name| Names.family(name) == family } && !Names.numbered?(group.name)
        end

        # Whether one that has failed, and is not to be told for sure, may be this one.
        def like?(failed, group)
          failed.file == group.file ||
            (!Names.place?(failed.name) && Names.family(failed.name) == Names.family(group.name))
        end

        # The files that have been loaded, for the log to forget what is no longer in them.
        def nothing_in(groups)
          groups.map(&:file).uniq.select { |file| $LOADED_FEATURES.include?(path(file)) }.to_h { |file| [file, []] }
        end

        def logged(file) = @entries.keys.select { |group| group.file == file }.map(&:name).sort

        # What is called so now may be another.
        def edited?(file) = File.mtime(path(file)) > File.mtime(@log.path)

        def path(file) = File.expand_path(file, @root)
        def name(file) = path(file).delete_prefix("#{@root}/")
      end
    end
  end
end
