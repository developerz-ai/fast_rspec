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
    Bundle = Struct.new(:named, :unrequired, :elsewhere, :versions, :needs, :load_path, :rspec_command,
                        keyword_init: true) do
      class << self
        def none = new(named: [], unrequired: [], elsewhere: {}, versions: {}, needs: {}, load_path: [])

        def current
          return none unless defined?(::Bundler) && ::Bundler::SharedHelpers.in_bundle?

          lines = ::Bundler.definition.dependencies
          new(named: lines.map(&:name), unrequired: lines.select { |line| unrequired?(line) }.map(&:name),
              elsewhere: elsewhere(lines), rspec_command: ::Bundler.which('rspec'),
              **resolved(::Bundler.load.specs.to_a))
        end

        private

        # A gemspec has no way to say `require: false`.
        def unrequired?(line)
          line.autorequire == [] || (line.respond_to?(:gemspec_dev_dep?) && line.gemspec_dev_dep?)
        end

        # Whoever is in the default group is there for all the others.
        def elsewhere(lines)
          ours = lines.find { |line| line.name == 'fast_rspec' }&.groups
          return {} if ours.nil? || ours.include?(:default)

          lines.to_h { |line| [line.name, line.groups - ours] }.reject { |_, groups| groups.empty? }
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

      def major(gem) = versions[gem]&.segments&.first

      # The gem whose file `require` finds.
      def provider(feature)
        file = feature.end_with?('.rb') ? feature : "#{feature}.rb"
        load_path.find { |_, directory| File.file?(File.join(directory, file)) }&.first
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
    end
  end
end
