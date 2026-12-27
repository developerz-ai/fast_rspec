# frozen_string_literal: true

require 'digest'
require 'json'

module FastRspec
  module Impact
    # What the last runs with `--changed` have learned: the files as they were, and for each group of tests what
    # of them it needed. All groups in it have passed with these very files, or with others that made no
    # difference to them. Anything wrong with it, and there is no record: then everything runs.
    class Record
      # `file` and `name` are those of its Runner::Group. The name is empty for a test file without any test.
      # `options` are the arguments that decide which tests it has. `home` has the files that were there before
      # any test ran, and whether each counts as a whole rather than by its Outline; it is nil if any file at all
      # counts. `own` has those that the group itself needed. If it has not `passed` these may be only some, and it
      # is to run whatever happens. `tests` tells the tests it had from others, where a class of the same name may
      # have others the next time.
      Group = Struct.new(:file, :name, :options, :home, :own, :passed, :tests)

      # Of `files` the digest by name, of `outlines` what Outline.summary returns. `outputs` are files
      # that the runs themselves write.
      attr_reader :files, :outlines, :outputs, :groups

      def initialize(files: {}, outlines: {}, outputs: [], groups: [])
        @files = files
        @outlines = outlines
        @outputs = outputs
        @groups = groups
      end

      # Whether there are tests in the file. Some are only called like one, with a class for others to inherit from.
      def tests?(name) = (@tests ||= @groups.reject { |group| group.name.empty? }.to_set(&:file)).include?(name)

      # Whether some group is known to run the file, so that all others are known not to.
      def loaded?(name)
        @loaded ||= [*homes.flat_map(&:keys), *@groups.flat_map { |group| group.own.to_a }].to_set
        @loaded.include?(name)
      end

      # A record is of use only to the same versions of everything that has no file here.
      HEADER = "# fast_rspec #{VERSION} --changed, #{RUBY_DESCRIPTION}\n".freeze

      # Each has a record of its own.
      FRAMEWORKS = %i[rspec minitest].freeze

      class << self
        # Nil if there is no place for one.
        def path(framework, log = Runner::RuntimeLog.local) = log.beside("changed-#{framework}")

        def load(path)
          header, digest, body = File.binread(path).split("\n", 3) if path
          return new unless body && "#{header}\n" == HEADER && digest == Digest::SHA256.hexdigest(body)

          parse(JSON.parse(body.force_encoding(Encoding::UTF_8)))
        rescue SystemCallError
          new
        end

        private

        def parse(data)
          names = data['files'].keys
          homes = data['homes'].map { |home| home.to_h { |index, whole| [names[index], whole] } }
          groups = data['groups'].map do |file, name, options, home, own, *rest|
            Group.new(file, name, options, (homes[home] if home), own.to_set { |index| names[index] }, *rest)
          end
          new(files: data['files'], outlines: data['outlines'], outputs: data['outputs'], groups: groups)
        end
      end

      def save(path)
        body = JSON.generate(to_h)
        Runner::RuntimeLog.replace_file(path, "#{HEADER}#{Digest::SHA256.hexdigest(body)}\n#{body}")
      end

      # The different ones among those of the groups.
      def homes = @groups.filter_map(&:home).uniq(&:object_id).uniq

      private

      def to_h
        places = @files.keys.each_with_index.to_h
        homes = self.homes
        groups = @groups.map do |group|
          own = group.own.filter_map { |name| places[name] }
          [group.file, group.name, group.options, homes.index(group.home), own, group.passed, group.tests]
        end
        homes.map! { |home| home.filter_map { |name, whole| [places[name], whole] if places.key?(name) } }
        { files: @files, outlines: @outlines, outputs: @outputs, groups: groups, homes: homes }
      end
    end
  end
end
