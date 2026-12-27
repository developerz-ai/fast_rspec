# frozen_string_literal: true

module FastRspec
  class Doctor
    # Lines that require something of a gem that is to go, or has gone, and that ours does not have. Each of them ends
    # in a LoadError then. In a Rakefile that is the end of every task, not only of those for tests.
    class Orphans
      # `alone` says that the line does nothing else, and that nothing is around it.
      Line = Struct.new(:file, :number, :feature, :gem, :alone) do
        def to_s = "#{file}:#{number}"

        # That of a parallel runner has no other use than the gem. Any other may be there for something that is missed.
        def useless? = alone && PARALLEL_RUNNERS.include?(gem)
      end

      FILES = %w[{app,config,db,features,lib,spec,test}/**/*.{rb,rake} bin/* config.ru Rakefile .simplecov].freeze
      ALONE = /^require[ (]['"][^'"]+['"]\)?[ \t]*(?:#.*)?$/
      # What follows a `require` that may fail.
      RESCUED = /\A(?:(?!^\s*end\b).)*?^\s*rescue\b[^\n]*\bLoadError\b/m

      # `left` is what `bundle` is without the replaced gems.
      def initialize(project, bundle, left)
        @project = project
        @bundle = bundle
        @left = left
        @gems = {}
      end

      def lines = @lines ||= @project.files(FILES).uniq.flat_map { |file| in_file(file) }

      private

      def in_file(file)
        text = @project.read(file)
        return [] unless text.match?(REQUIRE)

        lines = text.lines
        lines.each_with_index.filter_map do |line, index|
          feature = line[REQUIRE, 1]
          gem = feature && gem_of(feature)
          next if gem.nil? || own?(feature, file) || lines.drop(index + 1).join.match?(RESCUED)

          Line.new(file, index + 1, feature, gem, line.match?(ALONE))
        end
      end

      # Whether the project has it. It may have a parallel runner of its own, made after the gem and called like it.
      def own?(feature, file)
        [File.dirname(file), 'lib', 'spec', 'test'].any? do |directory|
          File.file?(@project.path("#{directory}/#{feature.delete_suffix('.rb')}.rb"))
        end
      end

      # The gem that a feature is lost with, if it is. Whose a parallel runner's are can be told without the gem.
      def gem_of(feature)
        @gems.fetch(feature) do
          gem = @bundle.provider(feature)
          gem = PARALLEL_RUNNERS.find { |runner| "#{feature}/".start_with?("#{runner}/") } unless REPLACED.include?(gem)
          @gems[feature] = (gem unless gem.nil? || @left.provider(feature))
        end
      end
    end
  end
end
