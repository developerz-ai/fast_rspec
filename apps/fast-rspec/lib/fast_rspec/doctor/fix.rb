# frozen_string_literal: true

require 'pathname'

module FastRspec
  class Doctor
    # `fast_rspec doctor --fix`: makes the changes that follow from what the doctor finds and that no part of the app
    # but its tests can notice. It says each one, and leaves the rest to the list.
    class Fix
      TESTS = %r{\A(?:features|spec|test)/}
      # What loads ours only if it is there, or later than at the start.
      SPECIAL_REQUIRE = /^(?!require['"( ]+fast_rspec['")]+\s*(?:#|$)).*require['"( ]+fast_rspec['"]/

      def initialize(root: Dir.pwd, bundle: nil, starts_over: Upstream::CommandLine.known?, out: $stdout)
        @root = root
        @project = Project.new(root)
        @bundle = bundle
        @starts_over = starts_over
        @out = out
      end

      def run
        problem = find_bundle unless @bundle
        return refuse(problem) if problem

        @before = @bundle
        gems = GemChanges.new(@project, @bundle, log) { |bundle| doctor(bundle) }
        gems.make
        @bundle = gems.bundle
        change_files(gems) if gems.ours?
        report(gems)
      rescue Source::Kept => e # before anything has changed, as each file is tried by itself later on
        refuse("the Gemfile or the gemspec cannot be edited, #{e.message}.")
      end

      private

      # Bundler's view of the project, which may not have started this process. Returns what is wrong, if anything.
      def find_bundle
        @bundle = Bundle.of_project
        return 'there is no Gemfile here.' unless @bundle.groups

        gemfile = ::Bundler.default_gemfile
        "this directory goes by #{gemfile}." unless gemfile.dirname.realpath == Pathname(@root).realpath
      rescue ::Bundler::GemNotFound => e
        "#{e.message.strip.chomp('.')}. Run `bundle install` first."
      rescue ::Bundler::BundlerError => e
        "Bundler cannot go by the Gemfile. It says:\n\n#{e.message.strip}"
      end

      def refuse(problem)
        @out.puts("Nothing changed: #{problem}")
        1
      end

      def doctor(bundle = @bundle) = Doctor.new(root: @root, bundle: bundle, starts_over: @starts_over, out: @out)
      def log = @log ||= Log.new(@out)

      # Each looks at what the one before has changed.
      def change_files(gems)
        make_up_for(gems)
        doctor.upstream_binstubs.each { |name, gem| change_binstub("bin/#{name}", gem) }
        hand_over if doctor.never_handed_over?
        doctor.first_lines.misled.each_value { |files| files.each { |file| load_first(file, %w[fast_rspec]) } }
        start_coverage(doctor.first_lines) if (@before.named - @before.unrequired).include?('simplecov')
      end

      # What Bundler.require or the old gems had loaded.
      def make_up_for(gems)
        gems.features.each { |file, features| load_first(file, features) }
        @project.files(HELPERS).each { |file| load_first(file, %w[fast_rspec]) } if gems.unloaded?
      end

      # Which `rspec` command a bundle with both has depends on what was installed last.
      def hand_over
        helper = 'spec/spec_helper.rb'
        load_first(helper, %w[fast_rspec]) if File.file?(@project.path(helper))
      end

      # Only where a line that is gone now had started it: not if that said `require: false`.
      def start_coverage(lines)
        return unless lines.coverage_never_started?

        lines.coverage_helpers.each { |file| load_first(file, lines.coverage_features) }
      end

      def change_binstub(file, gem)
        log.change(file, "starts fast_rspec in place of #{gem}") do
          source = Source.new(@project, file)
          source.tap { source.substitute(/(bin_path\(["'])#{gem}(["'])/, '\1fast_rspec\2') }
        end
      end

      def load_first(file, features)
        lines = features.map { |feature| "`require '#{feature}'`" }.join(' and ')
        log.change(file, "begins with #{lines}") do
          source = Source.new(@project, file)
          raise Source::Kept, 'it loads fast_rspec under a condition' if source.text.match?(SPECIAL_REQUIRE)

          source.tap { source.require_first(features) }
        end
      end

      def report(gems)
        log.finish
        threshold = doctor(@before).coverage_threshold
        status = doctor.run(also: [*gems.todo,
                                   *("#{threshold}. The next run cannot tell that any more" if threshold)])
        next_step(gems) if gems.changed?
        status
      end

      # Bundler overwrites those commands without a word. Where, it decides, as this process may have been given a gem
      # directory of its own.
      def next_step(gems)
        @out.puts('', 'Next: `bundle install`, and then the tests.')
        return unless gems.added? && @before.shared

        @out.puts('If your projects share a gem directory, our `rspec` and `minitest` commands take the place of ' \
                  "upstream's in it, for all of them. To keep them apart, begin with " \
                  '`bundle config set --local path vendor/bundle`.')
      end
    end
  end
end
