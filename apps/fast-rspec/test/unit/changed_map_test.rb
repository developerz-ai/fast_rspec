# frozen_string_literal: true

require 'test_helper'
require 'json'
require 'open3'
require 'tempfile'
require 'tmpdir'

# For every file in lib/, bin/changed has to run the suites that can notice a change of it. What
# those are is found out here without looking at its patterns.
class ChangedMapTest < Minitest::Test
  GEM = File.expand_path('../..', __dir__).freeze
  SCRIPT = File.expand_path('../../bin/changed', GEM).freeze
  COMPARISON = "#{GEM}/test/integration/command_line".freeze
  ORACLES = (Dir.children("#{GEM}/test/oracles") - %w[support]).freeze
  # What is not in a directory with the name of its gem.
  ALSO = { 'rspec/matchers' => %w[rspec-expectations],
           'rspec/support' => %w[rspec-core rspec-expectations rspec-mocks] }.freeze
  # Every project loads what is directly in lib/fast_rspec, and isolates its workers.
  IN_APPS = %r{\Alib/(?:generators/|fast_rspec/(?:(?:isolation|rails|runner|wiring)\b|rspec/rails\b|\w+\.rb))}
  ON_SERVERS = %r{\Alib/fast_rspec/(?:(?:isolation|runner|batteries/database_cleaner)\b|\w+\.rb)}
  # What only a command of its own loads.
  IN_NO_SUITE = %r{\Alib/fast_rspec/doctor\b}
  # The tests of our scripts, which `bin/check fast` runs when it is one of these that changed.
  OF_SCRIPTS = {
    'bin/changed' => %w[changed changed_map], 'bin/check' => %w[check], 'bin/integration' => %w[integration_script],
    'bin/support/stages.sh' => %w[check integration_script], 'bin/support/limits.sh' => %w[dev_scripts],
    '.github/workflows/ci.yml' => %w[ci_workflow], '.github/workflows/release.yml' => %w[ci_workflow],
    'bin/summarize' => %w[summarize],
    'apps/fast-rspec/test/oracles/support/runner.rb' => %w[oracles_runner],
    **%w[setup dev stop rake test].to_h { |name| ["bin/#{name}", %w[dev_scripts]] }
  }.freeze

  def test_no_file_escapes_the_suites_that_run_on_it
    skip 'the map is the same for every engine' unless RUBY_ENGINE == 'ruby'

    compared = loaded_by_the_command_lines
    kinds = kinds_of_files(compared)
    missing = areas_of_each(kinds).filter_map do |path, areas|
      suites = suites_that_notice(path, compared) - areas
      [path, suites] if suites.any?
    end

    assert_operator compared.size, :>, 200
    assert_empty missing.to_h

    narrowed = areas_of_each(kinds & compared, '--pull-request').reject { |_path, areas| areas.include?('every Ruby') }

    assert_empty narrowed.map(&:first), 'JRuby and TruffleRuby have to run all unit tests for what every run loads'
  end

  def test_the_tests_of_our_scripts_name_them
    chosen = OF_SCRIPTS.keys.zip(answers_for_each(OF_SCRIPTS.keys, '--unit-tests').lines).to_h
    missing = OF_SCRIPTS.to_h do |script, names|
      [script, names.map { |name| "test/unit/#{name}_test.rb" } - chosen.fetch(script).split]
    end

    assert_empty(missing.reject { |_script, tests| tests.empty? })
  end

  private

  def suites_that_notice(path, compared)
    return %w[code] if path.match?(IN_NO_SUITE) && !compared.include?(path)

    name = path[%r{\Alib/(?:compat|fast_rspec/batteries|fast_rspec)/(.*)}, 1].to_s
    suites = ['code', 'demo', *suites_of_its_gem(name)]
    suites << 'command_line' if compared.include?(path)
    suites << 'databases' if path.match?(ON_SERVERS)
    suites.push('rails-8.1', 'rails-7.2') if path.match?(IN_APPS)
    suites
  end

  # A gem's other entry points are its, and so is the suite of a newer major, which has that at its end.
  def suites_of_its_gem(name)
    own = ORACLES.select { |oracle| name.tr('-', '/').start_with?(oracle.sub(/-\d\z/, '').tr('-', '/')) }
    ALSO.each { |start, oracles| own |= oracles if name.start_with?(start) }
    own.empty? && name.start_with?('rspec') ? %w[rspec-core] : own
  end

  # Every file, but of each directory on the fifth level only one that is compared and one that is not:
  # no pattern looks further down.
  def kinds_of_files(compared)
    files = Dir.glob('lib/**/*', base: GEM).select { |path| File.file?("#{GEM}/#{path}") && !path.end_with?('.md') }
    files.uniq { |path| path.count('/') < 4 ? path : [path.split('/').first(4), compared.include?(path)] }
  end

  def areas_of_each(paths, *options)
    answers = answers_for_each(paths.map { |path| "apps/fast-rspec/#{path}" }, *options).split(/^(?=code=)/)

    assert_equal paths.size, answers.size
    paths.zip(answers.map { |answer| answer.scan(/^(\w+)=true$/).flatten + suites_in(answer) })
  end

  # What the script answers for each path if nothing else has changed. There are hundreds, so all in
  # one shell that starts no other program.
  def answers_for_each(paths, *options)
    shell = <<~'BASH'
      git() { if [ "$1" = diff ]; then printf '%s\0' "$path"; fi; }
      dirname() { echo "${1%/*}"; }
      mktemp() { echo "$LIST"; }
      rm() { :; }
      for path; do (set -- $OPTIONS HEAD; . "$0"); done
    BASH
    output, status = Tempfile.create('paths') do |list|
      Open3.capture2e({ 'LIST' => list.path, 'OPTIONS' => options.join(' ') }, 'bash', '-c', shell, SCRIPT, *paths)
    end

    assert_predicate status, :success?, output
    output
  end

  def suites_in(answer)
    units, integration, oracles = %w[units integration oracles].map { |key| JSON.parse(answer[/^#{key}=(.*)/, 1]) }
    whole = units.none? { |job| job['files'] } && units.map { |job| job['ruby'] }.uniq.size == 4
    [*('every Ruby' if whole), *integration, *oracles.flat_map { |job| job['suite'].split }]
  end

  def loaded_by_the_command_lines
    Dir.mktmpdir do |dir|
      File.write("#{dir}/list.rb", "at_exit { File.write(\"#{dir}/\#{$$}.list\", $LOADED_FEATURES.join(\"\\n\")) }\n")
      command_lines.each do |script, *args|
        command = [RbConfig.ruby, "-r#{dir}/list.rb", "#{GEM}/exe/#{script}", *args]
        # What fails does so on purpose, and to run it again loads nothing else.
        Open3.capture2e({ 'FAST_RSPEC_WORKERS' => '2', 'FAST_RSPEC_CONFIRM' => '0' }, *command, chdir: dir)
      end
      files = Dir["#{dir}/*.list"].flat_map { |list| File.readlines(list, chomp: true) }
      files.uniq.filter_map { |path| path.delete_prefix("#{GEM}/") if path.start_with?("#{GEM}/lib/") }
    end
  end

  # With the specs and tests of the comparison, in every format.
  def command_lines
    formats = %w[p d j h f].flat_map { |format| ['-f', format, '-o', File::NULL] }
    [['rspec', *formats, *Dir["#{COMPARISON}/specs/*.rb"]], ['minitest', *Dir["#{COMPARISON}/tests/*.rb"]]]
  end
end
