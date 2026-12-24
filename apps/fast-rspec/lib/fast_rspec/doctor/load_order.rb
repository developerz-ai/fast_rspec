# frozen_string_literal: true

module FastRspec
  class Doctor
    # What test files load, and in which order: ours, or a gem of the old stack that is found before ours. It follows
    # each `require` of another file that belongs to the tests, whatever that is called.
    class LoadOrder
      # Upstream's framework hands over to ours as soon as a file does one of these.
      LOADS_OURS = %r{^\s*(?:require ['"]fast_rspec['"]|Bundler\.require\b|require.*config/environment)}
      # `require File.expand_path('../helper', __FILE__)`
      BY_PATH = %r{^\s*require[ (]\s*File\.\w+\(.*?['"]/?([^'"]+)['"]}
      OF_TESTS = %r{(?:\A|/)(?:spec|test)/}
      # Upstream's process starts over with ours once something loads us.
      HANDED_OVER = %w[minitest rspec rspec-core].freeze

      # `starts_over` says whether that is possible here.
      def initialize(project, bundle, starts_over:)
        @project = project
        @bundle = bundle
        @starts_over = starts_over
        @events = {}
        @gems = {}
      end

      # What makes the difference, in order: `:ours`, or [gem, the file that loads it].
      def of(file)
        @events.fetch(file) do
          @events[file] = [] # for files that require each other
          @events[file] = @project.read(file).each_line.flat_map { |line| events_in(line, file) }
        end
      end

      # The gem of the old stack that comes before ours when this file is run, and the file that loads it.
      def misled(file)
        first = of(file).first
        return if first.nil? || first == :ours

        first unless @starts_over && HANDED_OVER.include?(first.first) && of(file).include?(:ours)
      end

      private

      def events_in(line, file)
        return [:ours] if line.match?(LOADS_OURS)

        feature = line[REQUIRE, 1] || line[BY_PATH, 1]
        return [] unless feature

        helper = own_file(feature, line, file)
        return of(helper) if helper

        gem = @gems.fetch(feature) { @gems[feature] = @bundle.misled_by([feature]) }
        gem ? [[gem, file]] : []
      end

      # The file of the tests that this is, if it is one. They are on the load path by their directory, or by its name.
      def own_file(feature, line, file)
        name = feature.end_with?('.rb') ? feature : "#{feature}.rb"
        beside = line.include?('__FILE__') ? file : File.dirname(file)
        top = file[%r{\A(?:.*/)?(?=(?:spec|test)/)}].to_s
        [File.join(beside, name), *["#{top}test/", "#{top}spec/", top].map { |directory| directory + name }]
          .map { |path| Pathname(path).cleanpath.to_s }
          .find { |path| path.match?(OF_TESTS) && path != file && File.file?(@project.path(path)) }
      end
    end
  end
end
