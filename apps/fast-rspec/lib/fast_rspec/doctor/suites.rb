# frozen_string_literal: true

module FastRspec
  class Doctor
    # The test files by the framework that they are written for, which is not always that of their directory: a project
    # may have specs of Minitest in spec/.
    class Suites
      SPECS = 'spec/**/*_spec.rb'
      TESTS = 'test/**/{test_*,*_test,spec_*,*_spec}.rb' # as the `minitest` command finds them
      REQUIRES_MINITEST = %r{^\s*require[ (]\s*['"]minitest(?:/|['"])}
      MENTIONS_RSPEC = %r{^[^#\n]*(?:\bRSpec\b|['"]rspec[/'"])}

      def initialize(project)
        @project = project
      end

      # { "rspec" => ["spec/a_spec.rb"], "minitest" => ["test/a_test.rb"] }
      def to_h
        @to_h ||= begin
          specs, tests = [SPECS, TESTS].map { |pattern| @project.files(pattern).grep_v(HELPER) }
          found = minitest_specs? ? { 'minitest' => specs + tests } : { 'rspec' => specs, 'minitest' => tests }
          found.reject { |_, files| files.empty? }
        end
      end

      # By what is in spec/ as a whole, as a spec need not say what it is for.
      def minitest_specs?
        return @minitest_specs if defined?(@minitest_specs)

        texts = @project.files('spec/**/*.rb').map { |file| @project.read(file) }
        @minitest_specs = texts.any?(REQUIRES_MINITEST) && texts.none?(MENTIONS_RSPEC) &&
                          @project.files('.rspec').empty?
      end
    end
  end
end
