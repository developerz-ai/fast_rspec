# frozen_string_literal: true

module FastRspec
  class Doctor
    # Why a gem that ours replaces cannot simply be taken out of the Gemfile, and what goes with it. `after` is the
    # bundle without all of them, `orphans` has what is to go from other files with it.
    class Stays
      # What is there without the test gems too, in production for example.
      APP_FILES = %w[{app,config,db,lib}/**/*.{rb,rake} bin/* config.ru Rakefile].freeze
      TEST_FILES = '{features,spec,test}/**/*.rb'
      FILES = [*APP_FILES, TEST_FILES, '.rspec', '.simplecov'].freeze
      CONSTANTS = {
        /\Arspec/ => /\bRSpec\b/, /\Aminitest/ => /\bMinitest\b/, /\Awebmock/ => /\bWebMock\b/, /\Avcr/ => /\bVCR\b/,
        /\Asimplecov/ => /\bSimpleCov\b/, /\Adatabase_cleaner/ => /\bDatabaseCleaner\b/,
        /\Aparallel_tests/ => /\bParallelTests\b/, /\Aturbo_tests/ => /\bTurboTests\b/
      }.freeze

      # `library` says that the project is a gem, which has no production.
      def initialize(project, bundle, after, commands, orphans, library:)
        @project = project
        @library = library
        @bundle = bundle
        @after = after
        @commands = commands
        @orphans = orphans
      end

      # `lines` are those that name the gem.
      def reason(gem, lines)
        return 'its line asks for a version that RubyGems does not have' if lines.any?(&:own_source?)

        loaded = lines.filter_map { |line| line.options[:require] }.find { |feature| feature != Upstream.feature(gem) }
        return "its line loads #{loaded.is_a?(String) ? loaded : 'more'}, which a helper has to do then" if loaded

        line = required(gem)
        in_use(gem) || ("#{line} requires #{line.feature}, which ours does not have" if line)
      end

      # What the project requires of gems that only the replaced ones bring along: { "parallel" => ["lib/a.rb"] }.
      def lost_gems
        lost = features_lost.reject { |feature, _| LostGems.part_of_ruby?(feature) }
        lost.group_by { |feature, _| @bundle.provider(feature) }.except(*REPLACED)
            .transform_values { |found| found.flat_map(&:last).uniq }
      end

      # Whether the tests use a gem without a `require`, as a plain Bundler.require loads it from the default group.
      # Ours is not there. In a Rails app Bundler.require loads the group of the environment too.
      def bundler_loads?(gem)
        return false if @project.rails? || !@bundle.elsewhere.key?(gem) || @bundle.unrequired.include?(gem)
        return false if gem.match?(/\A(?:rspec|minitest)/) # what starts the suite has loaded it

        feature = Upstream.feature(gem)
        !mentioning(gem, TEST_FILES).nil? && @project.files(TEST_FILES).none? do |file|
          @project.read(file).scan(REQUIRE).flatten.any? { |name| "#{name}/".start_with?("#{feature}/") }
        end
      end

      private

      def in_use(gem)
        if (user = caller_of(gem)) then "#{user} calls it"
        elsif (user = app_file(gem)) then "#{user} uses it, and may run where the gems for tests are missing"
        elsif bundler_loads?(gem) && @project.files(HELPERS).empty?
          'only Bundler.require loads it, and there is no helper that could'
        end
      end

      # A line that has to stay, and needs the gem or one that comes with it.
      def required(gem)
        brought = [gem, *(@bundle.without(@bundle.named - [gem]).needs.keys & REPLACED)]
        @orphans.find { |line| brought.include?(line.gem) && !line.useless? }
      end

      # Scripts and CI go on calling a parallel runner until somebody changes them.
      def caller_of(gem)
        return unless PARALLEL_RUNNERS.include?(gem)

        (@commands.parallel_runners + @commands.parallel_setups).first&.first || mentioning(gem, FILES)
      end

      def app_file(gem) = (mentioning(gem, APP_FILES) if !@library && @bundle.elsewhere.key?(gem))

      def mentioning(gem, files)
        pattern = CONSTANTS.find { |name, _| gem.match?(name) }&.last
        pattern && @project.files(files).uniq.find { |file| @project.read(file).match?(/^[^#\n]*#{pattern}/) }
      end

      # What the project requires and only finds in the bundle as it is, with the files.
      def features_lost
        @features_lost ||= begin
          required = @project.files(FILES).uniq.each_with_object({}) do |file, found|
            @project.read(file).scan(REQUIRE).flatten.uniq.each { |feature| (found[feature] ||= []) << file }
          end
          required.select { |feature, _| @bundle.provider(feature) && !@after.provider(feature) }
        end
      end
    end
  end
end
