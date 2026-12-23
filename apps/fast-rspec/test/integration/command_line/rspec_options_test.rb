# frozen_string_literal: true

require_relative 'helper'

# What decides which examples run and how the run is reported: flags and configuration.
class RSpecOptionsTest < Minitest::Test
  include CommandLineHelper

  SUITE = SPEC_SUITE

  # Without a test, as each is known and meant to differ: --version, which names our versions, and
  # the wording of the file that --init writes.
  <<~ARGUMENTS.each_line(chomp: true) do |args|
    -f p
    -f d
    -f h
    -f j
    -f f
    -f nope
    -f
    --format RSpec::Core::Formatters::DocumentationFormatter
    --format RSpec::Core::Formatters::BaseTextFormatter
    -f p -f d
    -f p -f j -o out.json -f h -o out/dir/r.html -f d -o doc.txt
    -o only.txt
    -o x.txt -f d
    -f h --force-color
    --color
    --force-color
    --force-color -f d
    --force-color --no-color
    --no-color --force-color
    --tty --color
    --dry-run
    --dry-run -f d
    --dry-run -f j
    --seed 42
    --seed 42 -f d
    --order rand:123 -f d
    --order rand --seed 3 -f d
    --order defined -f d
    --order nope
    --seed abc
    --fail-fast
    --fail-fast=2
    --fail-fast=3 -f d
    --fail-fast=0
    --fail-fast=x
    --fail-fast --no-fail-fast
    --next-failure
    --only-failures
    --profile 0
    --no-profile
    --failure-exit-code 7
    --failure-exit-code 0
    --error-exit-code 9
    -b --seed 1
    -w
    --help
    -h
    --wat
    --formt
    -z
    --no-
    --form doc
    --tag
    -r ./spec/spec_helper
    -r nothing_here
    -r ./lib/none -f d
    --options missing.opts
    --default-path spec/sub
    --default-path spec/sub spec/other_spec.rb
    --pattern '**/other*_spec.rb'
    -P 'spec/mixed_spec.rb,spec/sub/*_spec.rb'
    --exclude-pattern 'spec/sub/**/*_spec.rb'
    --exclude-pattern '**/*_spec.rb'
    spec/sub/third_spec.rb --exclude-pattern 'spec/sub/*'
    --drb
    -e nested
    -e nested -e 'Widget has'
    -e zzz
    -e 'Widget has a value' -f d
    -E 'runs [01]$'
    -E '('
    -t slow
    --tag slow -f d
    -t ~slow
    -t type:model
    -t type:other
    -t ~type:model
    -t slow -t db
    -t slow -t ~fast
    -t nothing
    -t ~nothing
    -t :slow
    -t slow -e deep
    spec/mixed_spec.rb:2 -t slow
    spec/mixed_spec.rb:3 -f d
    spec/mixed_spec.rb:9 -f d
    spec/mixed_spec.rb:1
    spec/mixed_spec.rb:0
    spec/mixed_spec.rb:900
    spec/mixed_spec.rb:2:3 -f d
    spec/mixed_spec.rb:2 spec/other_spec.rb:5:6 -f d
    spec/mixed_spec.rb:2 spec/other_spec.rb -f d
    'spec/mixed_spec.rb[1:2]' -f d
    'spec/mixed_spec.rb[1:1,1:8:1]' -f d
    'spec/mixed_spec.rb[1:8]' -f d
    'spec/mixed_spec.rb[9:9]'
    './spec/mixed_spec.rb[1:1]' './spec/mixed_spec.rb[1:2]'
    spec/sub
    spec/sub/
    ./spec/sub/third_spec.rb
    .
    spec/sub spec/other_spec.rb -f d
    spec/other_spec.rb spec/other_spec.rb -f d
    'spec/*_spec.rb'
    'spec/{mixed,other}_spec.rb'
    spec/none_spec.rb
    spec/none_spec.rb spec/other_spec.rb
    spec/none_spec.rb:4
    nope
    -- spec/other_spec.rb
  ARGUMENTS
    define_method("test_rspec #{args}") { assert_same_as_upstream("rspec #{args}", SUITE) }
  end

  ['3', '3.0', "'3'", 'three', ':three', 'true', 'false', 'nil'].each do |value|
    define_method("test_the_tag_value_#{value}") do
      spec = <<~RUBY
        RSpec.describe('t') do
          [3, '3', 3.0, :three, 'three', true, false, nil].each { |level| it(level.inspect, level: level) {} }
          it('without') {}
        end
      RUBY
      assert_same_as_upstream("rspec -f d -t level:#{value.shellescape}", { 'spec/a_spec.rb' => spec })
    end
  end

  def test_the_slowest_examples
    spec = "RSpec.describe('a') { it('x') {}; it('y') { sleep 1 } }\nRSpec.describe('b') { it('z') {} }\n"

    assert_same_as_upstream('rspec --profile 1', { 'spec/a_spec.rb' => spec })
    assert_same_as_upstream('rspec --profile 1 -f j', { 'spec/a_spec.rb' => spec })
  end

  def test_a_terminal
    assert_same_as_upstream('rspec', SUITE, terminal: true)
    assert_same_as_upstream('rspec -f d --no-color', SUITE, terminal: true)
    assert_same_as_upstream('rspec --color', SUITE, terminal: true, env: { 'NO_COLOR' => '1' })
  end

  def test_no_arguments
    assert_same_as_upstream('rspec', SUITE)
    assert_same_as_upstream('rspec', {})
  end

  def test_no_examples
    assert_same_as_upstream('rspec', { 'spec/a_spec.rb' => "puts 'nothing'\n" })
    assert_same_as_upstream('rspec -f d', { 'spec/a_spec.rb' => "RSpec.describe('empty') { describe('e2') { } }\n" })
    assert_same_as_upstream('rspec', { 'spec/a_spec.rb' => 'RSpec.configure { |c| c.fail_if_no_examples = true }' })
  end

  {
    'a focus' => ['c.filter_run_when_matching :focus', "fit('focused') {}; it('not') { raise 'x' }"],
    'no focus' => ['c.filter_run_when_matching :focus', "it('not') {}"],
    'a filter that matches nothing' => ['c.filter_run :focus', "it('not') {}"],
    'everything filtered out' => ['c.filter_run :focus; c.run_all_when_everything_filtered = true', "it('not') {}"],
    'exclusions' => ['c.filter_run_excluding slow: true, if: ->(v) { !v }',
                     "it('a', :slow) {}; it('b', if: false) {}; it('c') {}"]
  }.each do |name, (setting, examples)|
    define_method("test_a_configuration_with #{name}") do
      spec = "RSpec.configure { |c| #{setting} }\nRSpec.describe('f') { #{examples} }\n"

      assert_same_as_upstream('rspec -f d', { 'spec/a_spec.rb' => spec })
      assert_same_as_upstream('rspec -t slow', { 'spec/a_spec.rb' => spec })
    end
  end

  def test_bisect
    spec = <<~RUBY
      $log = []
      RSpec.describe 'B' do
        5.times { |i| it("p\#{i}") { $log << i } }
        it('fails after 3') { expect($log).not_to include 3 }
      end
    RUBY
    assert_same_as_upstream('rspec --bisect --order defined', { 'spec/a_spec.rb' => spec })
    assert_same_as_upstream('rspec --bisect', { 'spec/a_spec.rb' => SUITE['spec/other_spec.rb'] })
  end

  RAKEFILE = <<~'RUBY'
    require 'rspec/core/rake_task'
    RSpec::Core::RakeTask.new(:spec) { |t| t.rspec_opts = '-fd' }
    RSpec::Core::RakeTask.new(:soft) { |t| t.fail_on_error = false; t.failure_message = 'soft fail'; t.verbose = false }
    RSpec::Core::RakeTask.new(:named, [:x]) { |t, args| t.pattern = "spec/#{args[:x]}_spec.rb" }
  RUBY

  ['spec', 'soft', 'named[other]', 'spec SPEC=spec/other_spec.rb SPEC_OPTS=--dry-run', '-T'].each do |args|
    define_method("test_rake #{args}") { assert_same_as_upstream("rake #{args}", SUITE.merge('Rakefile' => RAKEFILE)) }
  end

  def test_autorun
    spec = "require 'rspec/autorun'\n#{SUITE['spec/mixed_spec.rb']}"

    assert_same_as_upstream('ruby a_spec.rb', { 'a_spec.rb' => spec })
    assert_same_as_upstream('ruby a_spec.rb -fd --seed 3', { 'a_spec.rb' => spec })
  end

  def test_the_runner_called_from_code
    script = <<~RUBY
      require 'rspec/core'
      p RSpec::Core::Runner.run(['spec/mixed_spec.rb'], $stderr, $stdout)
      RSpec.clear_examples
      p RSpec::Core::Runner.run(['spec/other_spec.rb', '-fd'])
    RUBY
    assert_same_as_upstream('ruby run.rb', SUITE.merge('run.rb' => script))
  end
end
