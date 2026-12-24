# frozen_string_literal: true

module FastRspec
  class Doctor
    # The files that name the project's gems: the Gemfile, and the gemspec where the Gemfile refers to it.
    class Manifests
      include Enumerable

      def initialize(project)
        @project = project
        @gemfile = Gemfile.new(project, project.files(%w[gems.rb Gemfile]).last)
        gemspecs = library? ? project.files('{,*}.gemspec') : []
        @gemspec = Gemspec.new(project, gemspecs.first) if gemspecs.one?
      end

      def each(&) = [@gemspec, @gemfile].compact.each(&)
      def named(gem) = flat_map { |manifest| manifest.lines.named(gem) }
      def names = flat_map { |manifest| manifest.lines.names }

      # Whether the project is a gem.
      def library? = @gemfile.lines.library?

      # Where a line for ours belongs. In a gemspec all Gemfiles of the project share it.
      def home
        [GemChanges::OURS, REPLACED].each do |gems|
          found = find { |manifest| manifest.lines.names.intersect?([*gems]) }
          return found if found
        end
        @gemfile
      end

      # The first of the other Gemfiles that get their test gems from this one, and would be left without any.
      def sharing(manifest)
        @project.files('gemfiles/*.gemfile').first if manifest.equal?(@gemspec) && !home.equal?(@gemspec)
      end

      # The groups for ours, where the gems that it replaces are in `used`: those for tests, not the ones an app has in
      # production. A gem has no production.
      def groups(used)
        return %i[development] if home.equal?(@gemspec)
        return %i[default] if library? && (used.empty? || used.include?(:default))

        tests = used & %i[development test]
        return used - %i[default] if tests.empty? && (used - %i[default]).any?

        tests.empty? ? %i[development test] : tests | %i[test]
      end
    end
  end
end
