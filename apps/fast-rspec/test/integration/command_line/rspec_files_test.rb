# frozen_string_literal: true

require_relative 'helper'

# The files a run reads and writes: option files, spec files that do not load, kept statuses.
class RSpecFilesTest < Minitest::Test
  include CommandLineHelper

  SUITE = SPEC_SUITE

  # Each value holds the files, whose names may start in the home directory, and the variables.
  {
    'project' => { '.rspec' => "--format doc\n--order defined\n" },
    'comments' => { '.rspec' => "# comment\n--format doc # trailing\n\n--tag ~slow\n" },
    'erb' => { '.rspec' => "--format <%= %w[doc].first %>\n" },
    'an invalid option' => { '.rspec' => "--wat\n" },
    'a helper' => { '.rspec' => "--require spec_helper\n", 'spec/spec_helper.rb' => "puts 'helper'\n" },
    'a missing helper' => { '.rspec' => "--require not_there\n" },
    'local' => { '.rspec' => "--format doc\n", '.rspec-local' => "--format json\n" },
    'home' => { '~/.rspec' => "--format doc\n" },
    'home and project' => { '~/.rspec' => "--format doc\n--fail-fast\n", '.rspec' => "--format json\n" },
    'xdg' => { '~/.config/rspec/options' => "--format doc\n" },
    'home before xdg' => { '~/.rspec' => "--format doc\n", '~/.config/rspec/options' => "--format json\n" },
    'a path' => { '.rspec' => "spec/other_spec.rb\n" },
    'a pattern' => { '.rspec' => "--pattern spec/sub/**/*_spec.rb\n" },
    'carriage returns' => { '.rspec' => "--format doc\r\n--order defined\r\n" },
    'several in a line' => { '.rspec' => "--format doc --order defined --seed 1\n" },
    'out' => { '.rspec' => "--format progress\n--format json\n--out r.json\n" }
  }.each do |name, files|
    define_method("test_option_files_with #{name}") { assert_same_as_upstream('rspec', SUITE.merge(files)) }
  end

  def test_option_files_and_flags
    files = { 'custom.opts' => "--format doc\n--tag slow\n", '.rspec' => "--tag ~db\n" }

    assert_same_as_upstream('rspec -O custom.opts', SUITE.merge(files))
    assert_same_as_upstream('rspec -t db', SUITE.merge(files))
  end

  ['--format doc', "-e 'Widget has' -f d", '--wat'].each do |options|
    define_method("test_SPEC_OPTS #{options}") do
      assert_same_as_upstream('rspec --format json', SUITE, env: { 'SPEC_OPTS' => options })
    end
  end

  {
    'syntax error' => "RSpec.describe 'x' do\n  it('y') { \nend\n",
    'missing library' => "require 'no_such_thing'\nRSpec.describe('x') { it('y') {} }\n",
    'missing constant' => "RSpec.describe(NoSuch) { it('y') {} }\n",
    'error in a group' => "RSpec.describe('g') { it('y') {}\n raise 'in group' }\n",
    'error with a cause' => "begin; raise 'inner'; rescue; raise 'outer'; end\n",
    'message of several lines' => "class E < StandardError; def message = \"multi\\nline\\n\"; end\nraise E\n",
    'abort' => "abort 'stop it'\n",
    'exit' => "exit 3\n",
    'warning' => "x = 1\ndef foo; end\ndef foo; end\n",
    'example outside of a group' => "it('x') {}\n",
    'group inside of an example' => "RSpec.describe('x') { it('y') { describe('z') {} }; it('l') { let(:a) { 1 } } }\n"
  }.each do |name, code|
    define_method("test_a_spec_file_with #{name}") do
      files = SUITE.merge('spec/bad_spec.rb' => code)

      assert_same_as_upstream('rspec', files)
      assert_same_as_upstream('rspec -w -f d --error-exit-code 4', files)
      assert_same_as_upstream('rspec -f j --failure-exit-code 5 --fail-fast', files)
    end
  end

  def test_a_helper_that_raises
    files = { '.rspec' => "-r spec_helper\n", 'spec/spec_helper.rb' => "raise 'helper'\n" }

    assert_same_as_upstream('rspec', SUITE.merge(files))
  end

  REMEMBERING = SUITE.merge(
    '.rspec' => "-r spec_helper\n",
    'spec/spec_helper.rb' => "RSpec.configure { |c| c.example_status_persistence_file_path = 'spec/examples.txt' }\n"
  ).freeze

  ['', 'spec/other_spec.rb', '--only-failures', '--only-failures -f d spec/sub', '--next-failure', '-n -f d',
   '--only-failures spec/other_spec.rb', '--only-failures -t slow', '--dry-run'].each do |args|
    define_method("test_after_a_run_whose_statuses_are_kept #{args}") do
      assert_same_as_upstream("rspec #{args}", REMEMBERING, first: 'rspec')
    end
  end

  def test_the_first_run_whose_statuses_are_kept
    assert_same_as_upstream('rspec', REMEMBERING)
    assert_same_as_upstream('rspec --only-failures', REMEMBERING)
    assert_same_as_upstream('rspec', REMEMBERING.merge('spec/bad_spec.rb' => "raise 'one'\n"))
  end
end
