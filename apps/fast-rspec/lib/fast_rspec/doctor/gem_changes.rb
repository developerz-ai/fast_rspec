# frozen_string_literal: true

module FastRspec
  class Doctor
    # What `--fix` does to the Gemfile and the gemspec, and the bundle that comes of it.
    class GemChanges
      OURS = 'fast_rspec'
      WANTED = "~> #{VERSION[/\A\d+\.\d+/]}".freeze

      # `todo` has what is left to do about the line with our gem, `features` what test files have to require now that
      # nothing else loads it, by file.
      attr_reader :bundle, :todo, :features

      # The block makes a doctor for a bundle.
      def initialize(project, bundle, log, &doctor)
        @project = project
        @bundle = @before = bundle
        @groups = bundle.groups
        @unrequired = bundle.unrequired
        @log = log
        @doctor = doctor
        @features = {}
        @todo = []
      end

      def added? = @added == true
      def ours? = @before.named.include?(OURS) || added?
      def changed? = @changed == true

      # Whether a helper has to load ours now, as Bundler.require loaded a gem that is gone.
      def unloaded? = @unloaded == true

      def make
        unless ours? || replaces_something?
          return @log.keep('fast_rspec was not added, as nothing here runs on RSpec or Minitest. Do so with ' \
                           '`bundle add fast_rspec`')
        end

        @ours = @groups[OURS] || manifests.groups(@groups.slice(*REPLACED).values.flatten.uniq)
        add_ours unless ours?
        return unless ours?

        exchange
        name_lost_gems
      end

      private

      def doctor = @doctor.call(@bundle)

      # Not in a project with another framework, or without any tests. A Rails app is made for Minitest.
      def replaces_something?
        @project.rails? || @before.named.intersect?(REPLACED) ||
          (@before.needs.keys.intersect?(%w[minitest rspec-core]) && doctor.suite_files.any?)
      end

      def add_ours
        old = manifests.find(&:for_older_rubies?)
        @added = edit(manifests.home, add: { OURS => { groups: @ours, version: WANTED, near: REPLACED } })
        return expect_ours unless @added
        return unless old

        @todo << "#{old.file} allows Rubies older than 3.2, which fast_rspec needs. If CI tests those, choose " \
                 'between the old gems and ours in the Gemfile, by RUBY_VERSION'
      end

      def expect_ours
        @todo << "add `gem '#{OURS}', '#{WANTED}'` to the Gemfile#{place(@ours)}"
        expect({ **@groups, OURS => @ours })
      end

      def exchange
        expect(@groups)
        orphans = doctor.orphans
        @stays = Stays.new(@project, @bundle, doctor.left, Commands.new(@project.root), orphans,
                           library: manifests.library?)
        gone = removable
        gone -= still_required(orphans, gone)
        edit_all(gone)
        @unloaded = (gone - @bundle.named).any? { |gem| @stays.bundler_loads?(gem) }
      end

      def edit_all(gone)
        quiet = doctor.to_unrequire
        files = manifests
        files.each do |manifest|
          other = files.sharing(manifest)
          next @log.keep("#{manifest.file}: #{other} goes by it, and has no line with #{OURS}") if other

          edit(manifest, remove: gone & manifest.lines.names, unrequire: quiet & silent(manifest))
        end
      end

      # Takes out the lines that are of no use without a parallel runner, ahead of the gem: better a gem that nothing
      # loads than a Rakefile that cannot load it. Returns the gems that such a line still needs.
      def still_required(orphans, gone)
        lines = orphans.select { |line| line.useless? && (gone.include?(line.gem) || !@bundle.needs.key?(line.gem)) }
        lines.group_by(&:file).reject { |file, in_it| take_out(file, in_it) }.values.flatten.map(&:gem)
      end

      def take_out(file, lines)
        @log.change(file, *lines.map { |line| "took out `require '#{line.feature}'`" }) do
          source = Source.new(@project, file)
          lines.sort_by(&:number).reverse_each { |line| source.remove_line(line.number) }
          source
        end
      end

      # Without those that something still needs.
      def removable
        doctor.replaced.reject do |gem|
          reason = @stays.reason(gem, manifests.named(gem))
          @log.keep("#{gem} stays in the bundle: #{reason}") if reason
        end
      end

      def name_lost_gems
        lost = lost_gems
        lines = lost.to_h { |gem, files, feature| [gem, { groups: groups_for(gem, files, feature) }] }
        lines.select! { |_, line| line[:groups] }
        doctor.absent_for_tools.each { |gem| lines[gem] = { groups: @ours, unrequired: true } }
        return unless edit(manifests.home, add: { **lines, **lost_deciders })

        lost.each do |gem, files, feature|
          files.each { |file| (@features[file] ||= []) << feature } if feature && lines.key?(gem)
        end
      end

      # [["diff-lcs", ["lib/a.rb"]]], with what the files have to require as a third.
      def lost_gems
        known = doctor.lost_gems.map { |gem, _, files, feature| [gem, files, feature] }
        others = @stays.lost_gems.except(*known.map(&:first)).to_a
        (known + others).reject { |gem, *| @bundle.needs.key?(gem) }
      end

      # A suite that ran on Minitest 5 because one of the old gems needed it is not to find itself on 6.
      def lost_deciders
        return {} unless doctor.suite_files.key?('minitest')

        lost = DECIDING.select { |gem, newest| !@bundle.needs.key?(gem) && @before.major(gem)&.<(newest) }
        lost.to_h { |gem, _| [gem, { groups: @ours, version: "~> #{@before.major(gem)}.0", unrequired: true }] }
      end

      # Where a gem that was only brought along belongs. None if that is not certain: a file of the app that has got by
      # without a `require` may be one that nobody loads in production.
      def groups_for(gem, files, feature)
        tests = files.all?(Fix::TESTS)
        groups_before(gem) || (@ours if tests) if tests || !feature
      end

      # The groups of the lines that are gone and had brought this gem.
      def groups_before(gem)
        origins = (@before.groups.keys - @groups.keys).select do |origin|
          @before.without(@before.named - [origin]).needs.key?(gem)
        end
        groups = @before.groups.values_at(*origins).flatten.uniq
        return if groups.empty?
        return [:default] if groups.include?(:default)

        (groups - @ours).empty? ? @ours : groups
      end

      def edit(manifest, remove: [], unrequire: [], add: {})
        return true if [remove, unrequire, add].all?(&:empty?)
        return false unless @log.change(manifest.file, *changes(remove, unrequire, add)) do
          manifest.edit(remove: remove, unrequire: unrequire, add: add)
        end

        @changed = true
        @unrequired |= unrequire | add.select { |_, line| line[:unrequired] }.keys
        expect({ **@groups.except(*(remove - manifests.names)), **add.transform_values { |line| line[:groups] } })
        true
      end

      def expect(groups)
        @groups = groups
        @bundle = @before.with(groups, unrequired: @unrequired)
      end

      def changes(remove, unrequire, add)
        [*add.map { |gem, line| "added #{gem}#{details(line)}#{place(line[:groups])}" },
         ("took out #{remove.sort.join(', ')}" if remove.any?),
         *unrequire.map { |gem| "added `require: false` to the line with #{gem}" }].compact
      end

      def details(line)
        details = [line[:version], ('require: false' if line[:unrequired])].compact
        " (#{details.join(', ')})" if details.any?
      end

      def place(groups)
        " in the group#{'s' if groups.size > 1} #{groups.join(' and ')}" unless groups == %i[default]
      end

      # Those that do not say themselves what is to be loaded.
      def silent(manifest)
        manifest.lines.names.reject { |gem| manifest.lines.named(gem).any? { |line| line.options.key?(:require) } }
      end

      # As they are now.
      def manifests = Manifests.new(@project)
    end
  end
end
