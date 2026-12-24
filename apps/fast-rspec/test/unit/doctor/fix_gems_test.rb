# frozen_string_literal: true

require 'test_helper'
require 'fast_rspec/doctor'
require_relative 'support/repair'

# What `fast_rspec doctor --fix` does to the Gemfile and the gemspec.
class DoctorFixGemsTest < Minitest::Test
  include DoctorRepair

  SPEC = "Gem::Specification.new do |s|\n  s.name = 'a'\n  s.version = '1'\n%send\n"
  RSPEC_LINE = "  s.add_development_dependency 'rspec', '~> 3'\n"

  def test_a_project_without_ours_gets_the_line_and_loses_the_others
    status, report, files = fix({ 'Gemfile' => RAILS, 'spec/a_spec.rb' => '' })

    assert_equal [0, "#{HEAD}gem 'rails'\n\n#{OUR_GROUP}"], [status, files['Gemfile']]
    assert_equal ['Changed:', "  - Gemfile: added fast_rspec (#{WANTED}) in the groups development and test",
                  '  - Gemfile: took out faker, rspec-rails, webmock'], report.lines(chomp: true).first(3)
    assert_match(/^Nothing left to do\.\n\nNext: `bundle install`, and then the tests\.\n\z/, report)
  end

  def test_a_second_run_changes_nothing
    first = fix({ 'Gemfile' => RAILS, 'spec/a_spec.rb' => '' }).last
    status, report, second = fix(first)

    assert_equal [0, first], [status, second]
    assert_match(/\ANothing changed\.\n\nfast_rspec /, report)
    refute_includes report, 'bundle install'
  end

  # Tests of a gem run without groups, and other Gemfiles of the project may go by the gemspec.
  def test_a_gem_keeps_its_lines_where_they_were
    ours = RSPEC_LINE.sub('rspec', 'fast_rspec').sub('~> 3', WANTED)
    [["#{HEAD}gemspec\n\ngem 'rspec'\n", '', "#{HEAD}gemspec\n\n#{OURS.lstrip}", ''],
     ["#{HEAD}gemspec\n", RSPEC_LINE, "#{HEAD}gemspec\n", ours]].each do |gemfile, lines, gemfile_after, lines_after|
      status, _, files = fix({ 'Gemfile' => gemfile, 'a.gemspec' => format(SPEC, lines) })

      assert_equal [0, gemfile_after, format(SPEC, lines_after)], [status, *files.values]
    end
  end

  # As `bundle add --group` leaves it. A gem has no production in which the group would matter.
  def test_a_gem_may_have_ours_in_another_group_than_the_old_ones
    ours = "gem 'fast_rspec', '~> 1.0', groups: %i[development test]\n"
    status, _, files = fix({ 'Gemfile' => "#{HEAD}gemspec\ngem 'rspec'\n#{ours}", 'a.gemspec' => format(SPEC, ''),
                             'Rakefile' => "RSpec::Core::RakeTask.new\n" })

    assert_equal [0, "#{HEAD}gemspec\n#{ours}"], [status, files['Gemfile']]
  end

  def test_a_gemspec_that_other_gemfiles_go_by_keeps_its_lines_if_ours_is_only_in_the_gemfile
    files = { 'Gemfile' => "#{HEAD}gemspec\ngem 'fast_rspec'\n", 'gemfiles/old.gemfile' => "gemspec path: '..'\n",
              'a.gemspec' => format(SPEC, RSPEC_LINE) }
    status, report, after = fix(files)

    assert_equal [1, files], [status, after]
    assert_includes report, 'a.gemspec: gemfiles/old.gemfile goes by it, and has no line with fast_rspec'
  end

  def test_a_gem_for_older_rubies_is_told_what_ci_needs
    old = "  s.required_ruby_version = '>= 2.7'\n"
    told = [['', RSPEC_LINE], ['', old.sub('2.7', '3.2') + RSPEC_LINE], ['', old + RSPEC_LINE], ["gem 'rspec'\n", old]]
           .map do |gem, lines|
      fix({ 'Gemfile' => "#{HEAD}gemspec\n#{gem}", 'a.gemspec' => format(SPEC, lines) })[1]
        .include?('a.gemspec allows Rubies older than 3.2')
    end

    assert_equal [false, false, true, true], told
  end

  # Its version decides how ours behaves.
  def test_a_line_for_minitest_5_stays_but_loads_nothing
    after = test_group("  gem 'minitest', '~> 5.0'\n", versions: { 'minitest' => Gem::Version.new('5.27.0') })

    assert_equal "#{OURS}  gem 'minitest', '~> 5.0', require: false\n", after
  end

  # Nothing else would say that the suite is on Minitest 6 now.
  def test_minitest_5_stays_where_only_an_old_gem_had_brought_it
    after = %w[5.27.0 6.1.0].map do |version|
      bundle = { needs: { 'factory_bot' => %w[minitest] }, versions: { 'minitest' => Gem::Version.new(version) } }
      test_group("  gem 'factory_bot'\n", { 'test/a_test.rb' => '' }, **bundle)
    end

    assert_equal ["#{OURS}  gem 'minitest', '~> 5.0', require: false\n", OURS], after
  end

  # In production these gems go on being the original ones.
  def test_what_the_app_may_use_without_the_test_gems_stays
    status, report, files = fix({ 'Gemfile' => "#{HEAD}gem 'faker'\ngem 'vcr'\ngem 'webmock'\n",
                                  'lib/tape.rb' => "VCR.version\n", 'spec/a_spec.rb' => '' })

    assert_equal [1, "#{HEAD}gem 'faker'\ngem 'vcr'\n\n#{OUR_GROUP}"], [status, files['Gemfile']]
    assert_includes report, 'vcr stays in the bundle: lib/tape.rb uses it, and may run where'
    assert_includes report, '- faker is in the group default, which fast_rspec is not in. If something other than tests'
  end

  def test_lines_that_say_more_than_the_name_stay
    { "gem 'webmock', require: 'webmock/rspec'" => 'its line loads webmock/rspec, which a helper has to do then',
      "gem 'webmock', github: 'a/webmock'" => 'its line asks for a version that RubyGems does not have' }
      .each do |line, reason|
        _, report, files = fix({ 'Gemfile' => "#{HEAD}group :test do\n  #{line}\nend\n" })

        assert_includes report, "webmock stays in the bundle: #{reason}"
        assert_includes files['Gemfile'], line
      end
  end

  # CI goes on calling it until somebody changes that, and a Rakefile that cannot load it ends every task.
  def test_a_parallel_runner_stays_while_something_calls_it
    lines = "  gem 'parallel_tests'\n  gem 'rspec'\n"

    assert_equal OURS, test_group(lines)
    { 'Rakefile' => "require 'parallel_tests/tasks'\nParallelTests\n",
      'lib/tasks/a.rake' => "if ENV['CI']\n  require 'parallel_tests/tasks'\nend\n",
      '.github/workflows/ci.yml' => "- run: parallel_rspec spec\n" }.each do |file, text|
      report = fix({ 'Gemfile' => "#{HEAD}group :test do\n#{lines}end\n", file => text })[1]

      assert_equal "#{OURS}  gem 'parallel_tests'\n", test_group(lines, { file => text })
      assert_match(/parallel_tests stays in the bundle: #{Regexp.escape(file)}/, report)
    end
  end

  # With the gem alone gone every rake task would end in a LoadError.
  def test_a_line_that_only_loads_a_parallel_runner_goes_with_it
    rakefile = "require_relative 'app'\n\nrequire \"parallel_tests/tasks\" # for CI\n\nApp.load_tasks\n"
    gemfile = "#{HEAD}group :test do\n%s  gem 'fast_rspec'\nend\n"
    after = ["  gem 'parallel_tests'\n", ''].map do |line|
      fix({ 'Gemfile' => format(gemfile, line), 'Rakefile' => rakefile }).values_at(0, 2)
    end

    assert_equal [[0, { 'Gemfile' => format(gemfile, ''),
                        'Rakefile' => "require_relative 'app'\n\nApp.load_tasks\n" }]] * 2, after
  end

  # Such a file does without the gem already.
  def test_a_require_that_may_fail_keeps_no_gem
    rakefile = "begin\n  require 'parallel_tests/tasks'\nrescue LoadError\n  nil\nend\n"
    files = { 'Gemfile' => "#{HEAD}group :test do\n  gem 'parallel_tests'\nend\n", 'Rakefile' => rakefile }
    status, _, after = fix(files)

    assert_equal [0, "#{HEAD}group :test do\n#{OURS}end\n", rakefile], [status, *after.values]
  end

  # All or nothing: half of a stack is worse than the one that was there.
  def test_a_gemfile_that_is_not_plain_is_left_alone
    conditional = 'the line with webmock depends on a condition'
    { "%w[rspec-core rspec-mocks].each { |name| gem name }\ngem 'vcr'\n" => 'not every gem in it is written out',
      "eval_gemfile 'more.rb'\ngem 'vcr'\n" => 'it evaluates another file',
      "gem 'vcr'\nif ENV['X']\n  gem 'a'\nelse\n  gem 'webmock'\nend\n" => conditional,
      "gem 'vcr'\ngem 'webmock' unless ENV['X']\n" => conditional }.each do |lines, reason|
      files = { 'Gemfile' => HEAD + lines, 'more.rb' => '', 'bin/rspec' => 'Gem.bin_path("rspec-core", "rspec")' }
      status, report, after = fix(files)

      assert_equal [1, files], [status, after], lines
      assert_includes report, "Gemfile: #{reason}"
      assert_includes report, "add `gem 'fast_rspec', '#{WANTED}'` to the Gemfile in the groups development and test"
    end
  end

  # Known by the file it has, whatever its name.
  def test_any_gem_that_goes_with_a_removed_one_is_kept_if_a_file_requires_it
    Dir.mktmpdir do |gems|
      write(gems, 'bus/wheels.rb' => '')
      after = test_group("  gem 'vcr'\n", { 'lib/a.rb' => "require 'wheels'\n" },
                         needs: { 'vcr' => %w[bus] }, load_path: [['bus', "#{gems}/bus"]])

      assert_equal "#{OURS}  gem 'bus'\n", after
    end
  end

  # Git can bring back what is in a commit, and nothing else.
  def test_lines_that_are_not_committed_are_never_taken_away
    { "gem 'pry'\n" => false, "gem 'vcr'\n" => true }.each do |line, refused|
      Dir.mktmpdir do |root|
        write(root, 'Gemfile' => RAILS)
        commit(root)
        write(root, 'Gemfile' => RAILS + line)
        report = fix_in(root).last
        gemfile = File.read("#{root}/Gemfile")

        assert_equal [true, refused], [line, "gem 'webmock'"].map { |text| gemfile.include?(text) }, report
        assert_includes report, "added fast_rspec (#{WANTED}) in the groups development and test. Your own uncommitted"
        assert_equal refused, report.include?("git does not have this line of it yet, commit it first: gem 'vcr'")
      end
    end
  end

  # Another project may go by it too.
  def test_a_gemfile_that_is_a_link_out_of_the_project_is_refused
    Dir.mktmpdir do |root|
      write(root, 'shared' => RAILS, 'app/spec/a_spec.rb' => '')
      File.symlink('../shared', "#{root}/app/Gemfile")
      status, report = fix_in("#{root}/app")

      assert_equal [1, RAILS], [status, File.read("#{root}/shared")]
      assert_match(%r{\ANothing changed: the Gemfile .* cannot be edited, it is a link to .*/shared\.\n\z}, report)
    end
  end

  def test_a_project_that_has_nothing_to_replace_is_left_alone
    files = { 'Gemfile' => "#{HEAD}gem 'test-unit'\n", 'test/test_a.rb' => "require 'test/unit'\n" }
    status, report, after = fix(files)

    assert_equal [0, files], [status, after]
    assert_match(/\ANothing changed\.\n/, report)
    assert_includes report, 'fast_rspec was not added, as nothing here runs on RSpec or Minitest. Do so with `bundle'
  end

  # The generator for RSpec that the doctor names is one of ours.
  def test_a_new_rails_app_gets_the_line
    status, report, files = fix({ 'Gemfile' => "#{HEAD}gem 'rails'\n", 'bin/rails' => '' })

    assert_equal [0, "#{HEAD}gem 'rails'\n\n#{OUR_GROUP}"], [status, files['Gemfile']]
    assert_includes report, 'No tests yet: `bin/rails generate rspec:install` sets up RSpec'
  end
end
