# frozen_string_literal: true

require 'test_helper'
require 'fast_rspec/impact'

# What has to run, by a record of two test files: `a` has loaded app/a.rb itself, `b` has not. app/home.rb was there
# before both, and its methods ran in neither.
class ImpactSelectionTest < Minitest::Test
  Selection = FastRspec::Impact::Selection
  Record = FastRspec::Impact::Record
  A = 'spec/a_spec.rb'
  B = 'spec/b_spec.rb'
  FILES = {
    A => "require 'rails_helper'\nRSpec.describe('a') { it { } }",
    B => "require 'rails_helper'\nRSpec.describe('b') { it { } }",
    'app/a.rb' => 'class A; end', 'app/home.rb' => "class Home\n  def a = 1\nend",
    'app/early.rb' => "class Early\n  def self.a = 1\nend", 'app/unused.rb' => 'class Unused; end',
    'app/views/a.html.erb' => '<p>', 'config/a.yml' => 'a: 1', 'config/routes.rb' => 'routes',
    'db/schema.rb' => 'schema', 'test/helper.rb' => 'x = 1', 'out.txt' => 'before', 'README.md' => 'a'
  }.freeze

  # Stand-ins for a Snapshot and a Suite.
  Files = Struct.new(:contents) do
    def digests = contents
    def read(name) = contents[name]
  end
  Suite = Struct.new(:files, :options) do
    def test?(name) = name.end_with?('_spec.rb')
    def others?(name) = name.start_with?('test/')
  end

  def setup
    skip 'no Prism' unless FastRspec::Impact::Outline.available?
  end

  def test_nothing_has_changed
    assert_empty reasons
  end

  def test_code_that_a_test_has_loaded_or_run_counts_for_that_one
    ['app/a.rb', 'app/views/a.html.erb', A].each do |file|
      assert_equal({ A => file }, reasons({ file => "#{FILES[file]} # x" }))
    end
  end

  def test_code_that_was_there_before_counts_by_its_outline
    assert_empty reasons({ 'app/home.rb' => "class Home\n  # why\n  def a = 2\nend" })
    assert_equal everything('app/home.rb'), reasons({ 'app/home.rb' => "class Home\n  def b = 1\nend" })
    assert_equal everything('app/early.rb'), reasons({ 'app/early.rb' => "class Early\n  def self.a = 2\nend" })
  end

  def test_what_nobody_can_attribute_counts_for_all
    ['config/a.yml', 'config/routes.rb', 'db/schema.rb', 'out.txt'].each do |file|
      assert_equal everything(file), reasons({ file => 'x' }), file
    end
  end

  # A test that loads it later on has changed itself, or something that it needs.
  def test_what_no_test_has_loaded_or_read_counts_for_none
    ['app/unused.rb', 'README.md'].each do |file|
      assert_empty reasons({ file => 'x' })
      assert_equal everything(file), reasons({ file => nil }), 'as somebody may look which files there are'
    end
  end

  def test_new_files_and_those_that_are_gone_count_for_all
    ['app/new.rb', 'app/views/_a.html.erb', 'spec/support/x.rb'].each do |file|
      assert_equal everything(file), reasons({ file => 'x' })
    end
    ['app/a.rb', 'app/home.rb', 'config/a.yml'].each { |file| assert_equal everything(file), reasons({ file => nil }) }
  end

  def test_a_test_file_that_is_new_or_gone_counts_for_itself
    assert_equal({ 'spec/c_spec.rb' => :unknown }, reasons({ 'spec/c_spec.rb' => FILES[A] }))
    assert_empty reasons({ B => nil })
  end

  def test_what_a_test_file_does_for_others_counts_for_them
    assert_equal({ A => A, B => A }, reasons({ A => "X = 1\n#{FILES[A]}" }))
    new = 'spec/c_spec.rb'

    assert_equal({ A => new, B => new, new => :unknown }, reasons({ new => "class X; end\n#{FILES[A]}" }))
    assert_equal({ A => new, B => new, new => :unknown }, reasons({ new => "require 'csv'\n#{FILES[A]}" }))
  end

  def test_the_other_suite_and_what_the_tests_write_do_not_count
    ['x = 2', nil].each { |content| assert_empty reasons({ 'test/helper.rb' => content }) }
    assert_empty reasons({ 'test/a_test.rb' => 'x' })
    assert_empty reasons({ 'out.txt' => 'after' }, record: record(outputs: ['out.txt']))
  end

  def test_what_has_not_passed_runs_again
    failed = record(passed: false)

    assert_equal({ A => :failed }, reasons({}, record: failed))
    # It is known what the file is for: the others, which have passed, did without.
    assert_equal({ A => :failed }, reasons({ 'app/a.rb' => 'x' }, record: failed))
    assert_equal({ A => :failed, B => 'app/new.rb' }, reasons({ 'app/new.rb' => 'x' }, record: failed))
  end

  # Where all have to run, they are what somebody waits for who has just edited the file.
  def test_the_tests_that_need_what_has_changed_are_nearest
    everybodys = { 'app/early.rb' => 'x' }
    found = [{}, { 'app/a.rb' => 'x' }, { 'spec/c_spec.rb' => FILES[A] }].map do |edit|
      selection(everybodys.merge(edit)).nearest
    end

    assert_equal [[], [A], ['spec/c_spec.rb']], found
    assert_empty selection({ 'app/a.rb' => 'x' }).nearest, 'as there are no others'
  end

  # As it may have started a program that runs any of it.
  def test_a_test_that_can_need_any_file
    edit = { 'app/home.rb' => "class Home\n  def a = 2\nend" }

    assert_equal({ A => 'app/home.rb' }, reasons(edit, record: record(home: nil)))
    assert_empty reasons({}, record: record(home: nil))
  end

  def test_other_options_may_mean_other_tests
    assert_equal everything(:unknown), reasons({}, options: '--tag slow')
  end

  # The test class may be made by a file that is no test itself, and which file calls that nobody knows.
  def test_a_group_of_unknown_origin
    stray = record
    stray.groups << Record::Group.new('spec/support/x.rb', 'Shared', '', {}, Set['app/a.rb'], true)

    assert_equal everything('app/a.rb'), reasons({ 'app/a.rb' => 'x' }, record: stray)
  end

  private

  def reasons(...) = selection(...).reasons

  def selection(edits = {}, record: self.record, options: '')
    contents = FILES.merge(edits).compact
    Selection.new(record, Files.new(contents), Suite.new(contents.keys.grep(/_spec\.rb/), options))
  end

  def everything(reason) = { A => reason, B => reason }

  # What the group in A has needed, and whether it has passed.
  def record(home: self.home, passed: true, outputs: [])
    own = Set[A, 'app/a.rb', 'app/views/a.html.erb']
    outlines = [A, B, 'app/home.rb'].to_h do |name|
      [name, FastRspec::Impact::Outline.summary(FILES[name], name, tests: name.start_with?('spec'))]
    end
    groups = [Record::Group.new(A, '1', '', home, own, passed),
              Record::Group.new(B, '1', '', self.home, Set[B], true)]
    Record.new(files: FILES, outlines: outlines, outputs: outputs, groups: groups)
  end

  def home = { A => false, B => false, 'app/home.rb' => false, 'app/early.rb' => true, 'config/routes.rb' => true }
end
