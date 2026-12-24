# frozen_string_literal: true

module FastRspec
  class Doctor
    # What Bundler says about the project.
    #
    # named          the gems in the Gemfile, or in a gemspec it refers to
    # unrequired     those of them that Bundler.require leaves alone
    # elsewhere      the groups that a gem of the Gemfile is in and we are not, by the gem's name
    # versions       of every gem in the bundle, by name
    # needs          the names of the gems that each one depends on
    # load_path      what a process of this bundle starts with, as [gem, directory] pairs. Our own
    #                $LOAD_PATH would not do: we have already put ourselves first there
    # rspec_command  the script that `bundle exec rspec` runs
    # groups         that each gem of the Gemfile is in, by its name
    # shared         whether upstream's `rspec` or `minitest` is among the commands that all projects have in common
    Bundle = Struct.new(:named, :unrequired, :elsewhere, :versions, :needs, :load_path, :rspec_command, :groups,
                        :shared, keyword_init: true) do
      class << self
        def none = new(named: [], unrequired: [], elsewhere: {}, versions: {}, needs: {}, load_path: [])

        def current
          return none unless defined?(::Bundler) && ::Bundler::SharedHelpers.in_bundle?

          lines = ::Bundler.definition.dependencies
          groups = lines.group_by(&:name).transform_values { |same| same.flat_map(&:groups).uniq }
          new(named: lines.map(&:name), unrequired: lines.select { |line| unrequired?(line) }.map(&:name),
              elsewhere: elsewhere(groups), rspec_command: ::Bundler.which('rspec'), groups: groups,
              **resolved(::Bundler.load.specs.to_a))
        end

        # For a process that was not started with this bundle.
        def of_project
          require 'bundler'
          current.tap { |bundle| bundle.shared = shared_commands? if bundle.groups }
        end

        # Whoever is in the default group is there for all the others.
        def elsewhere(groups)
          ours = groups['fast_rspec']
          return {} if ours.nil? || ours.include?(:default)

          groups.transform_values { |all| all - ours }.reject { |_, others| others.empty? }
        end

        private

        def shared_commands?
          return false unless ::Bundler.use_system_gems?

          directories = Gem.path.map { |path| path == Gem.default_dir ? Gem.default_bindir : File.join(path, 'bin') }
          directories.any? do |directory|
            BINSTUBS.any? do |name, gem|
              script = File.join(directory, name)
              File.file?(script) && File.binread(script).match?(/bin_path\(['"]#{gem}['"]/)
            end
          end
        end

        # A gemspec has no way to say `require: false`.
        def unrequired?(line)
          line.autorequire == [] || (line.respond_to?(:gemspec_dev_dep?) && line.gemspec_dev_dep?)
        end

        # Bundler puts the last gem of its order first on the load path.
        def resolved(specs)
          { versions: specs.to_h { |spec| [spec.name, spec.version] },
            needs: specs.to_h { |spec| [spec.name, spec.runtime_dependencies.map(&:name)] },
            load_path: specs.reverse.flat_map { |spec| spec.load_paths.map { |path| [spec.name, path] } } }
        end
      end

      # The lines whose version makes ours behave like an older major.
      def deciding
        named.select { |gem| DECIDING.key?(gem) && major(gem)&.<(DECIDING[gem]) }
      end

      # This bundle after `bundle remove`, which leaves a gem in it that another one needs.
      def without(gems)
        left = []
        queue = named - gems
        while (gem = queue.shift)
          left << gem
          queue.concat(needs.fetch(gem, []) - left - queue)
        end
        self.class.new(**to_h, named: named - gems, needs: needs.slice(*left),
                               load_path: load_path.select { |entry| left.include?(entry.first) })
      end

      # This bundle after `bundle install`, if the Gemfile names these gems, each in these groups. It may not know us
      # yet, so what we bring along is told here.
      def with(groups, unrequired:)
        known = { 'fast_rspec' => [], **needs }
        paths = load_path.group_by(&:first).transform_values { |entries| entries.map(&:last) }
        paths = { 'fast_rspec' => [COMPAT, LIB], **paths }
        order = order_of(groups.keys, known)
        ahead = order.reverse.flat_map { |gem| paths.fetch(gem, []).map { |path| [gem, path] } }
        self.class.new(**to_h, named: groups.keys, unrequired: unrequired & groups.keys, groups: groups,
                               elsewhere: self.class.elsewhere(groups), versions: versions.slice(*order),
                               needs: known.slice(*order), load_path: ahead)
      end

      def major(gem) = versions[gem]&.segments&.first

      # The gem whose file `require` finds. Asked for every `require` of the project, most of which name the
      # same few files, and the load path has a directory or more for each gem.
      def provider(feature)
        @providers ||= {}
        @providers.fetch(feature) { @providers[feature] = search(feature) }
      end

      # The replaced gems that are found before us.
      def ahead
        @ahead ||= (needs.keys & BUILT_IN).select { |gem| provider(Upstream.feature(gem)) == gem }
      end

      # The gem of the old stack these `require`s load, if they do so before anything loads ours,
      # which puts us first from there on.
      def misled_by(features)
        before = features.take_while { |feature| provider(feature) != 'fast_rspec' && !feature.match?(HELPER) }
        before.map { |feature| provider(feature) }.flat_map { |gem| [gem, *needs[gem]] & ahead }.first
      end

      private

      def search(feature)
        file = feature.end_with?('.rb') ? feature : "#{feature}.rb"
        load_path.find { |_, directory| File.file?(File.join(directory, file)) }&.first
      end

      # As Bundler sorts them: by name, but what a gem needs comes ahead of it.
      def order_of(names, needs)
        all = names.dup
        all.each { |gem| all.concat((needs.fetch(gem, []) & needs.keys) - all) }
        seen = {}
        order = []
        visit = lambda do |gem|
          next if seen[gem]

          seen[gem] = true
          (needs.fetch(gem, []) & needs.keys).sort.each(&visit)
          order << gem
        end
        all.sort.each(&visit)
        order
      end
    end
  end
end
