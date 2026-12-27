# frozen_string_literal: true

require 'test_helper'
require_relative 'support/command'

class RSpecCoreLifecycleTest < Minitest::Test
  include RSpecCore::Command

  NESTED_HOOKS = <<~RUBY
    RSpec.configure do |c|
      c.before(:suite) { LOG << 'suite' }
      c.after(:suite) { LOG << 'suite-after' }
      c.before(:context) { LOG << 'config-context' }
      c.around { |example| LOG << 'config-around'; example.run; LOG << 'config-around-end' }
      c.before { LOG << 'config-each' }
      c.after { LOG << 'config-after' }
    end
    RSpec.describe 'g' do
      before(:context) { LOG << 'context' }
      after(:context) { LOG << 'context-after' }
      around { |example| LOG << 'around'; example.run; LOG << 'around-end' }
      before { LOG << 'outer' }
      after { LOG << 'outer-after' }
      describe('n') do
        before { LOG << 'inner' }
        after { LOG << 'inner-after' }
        it('e') { LOG << 'body' }
      end
    end
  RUBY

  def test_hooks_run_from_the_outside_in_and_back
    assert_equal %w[suite config-context context config-around around config-each outer inner body inner-after
                    outer-after config-after around-end config-around-end context-after suite-after], log(NESTED_HOOKS)
  end

  # Ruby 3.4 and later warn, once per method, of a block that the method called ignores.
  def test_warnings_are_about_the_suite_only
    skip 'since Ruby 3.4' unless Warning.respond_to?(:categories) && Warning.categories.include?(:strict_unused_block)

    result = run_spec(<<~RUBY, env: { 'RUBYOPT' => '-W:strict_unused_block' })
      RSpec.describe('g') do
        subject { 1 }
        before(:context) do
          subject
        rescue RuntimeError
          @refused = true
        end
        it('a') { expect(@refused).to be(true) }
      end
    RUBY

    assert_equal ['', 0], [result.err, result.status]
  end

  def test_an_included_module_may_use_what_the_configuration_extends_groups_with
    assert_equal %w[extended], log(<<~RUBY)
      module Extension; def helper = LOG << 'extended'; end
      module Inclusion; def self.included(group) = group.helper; end
      RSpec.configure { |c| c.include Inclusion; c.extend Extension }
      RSpec.describe('g') { it('e') {} }
    RUBY
  end

  # The chain of hooks is cached per group, so adding one has to drop what was cached.
  def test_hook_added_while_running_applies_to_later_examples
    assert_equal %w[first late second], log(<<~RUBY)
      RSpec.describe 'g' do
        it('one') { LOG << 'first'; self.class.before { LOG << 'late' } }
        it('two') { LOG << 'second' }
      end
    RUBY
  end

  def test_hooks_and_modules_filtered_by_metadata
    assert_equal %w[db from-module plain], log(<<~RUBY)
      mod = Module.new { def helper = LOG << 'from-module' }
      RSpec.configure do |c|
        c.before(:each, db: true) { LOG << 'db' }
        c.include mod, :db
      end
      RSpec.describe 'g' do
        it('a', :db) { helper }
        it('b') { LOG << (respond_to?(:helper) ? 'leaked' : 'plain') }
      end
    RUBY
  end

  def test_metadata_set_in_a_hook_selects_later_hooks
    assert_equal %w[late], log(<<~RUBY)
      RSpec.describe 'g' do
        after(:each, :marked) { LOG << 'late' }
        before { |example| example.metadata[:marked] = true }
        it('a') {}
      end
    RUBY
  end

  def test_let_is_memoized_per_example_and_supers
    assert_equal %w[1 1 2 [2]], log(<<~RUBY)
      count = 0
      RSpec.describe 'g' do
        let(:value) { count += 1 }
        it('a') { LOG << value.to_s << value.to_s }
        it('b') { LOG << value.to_s }
        describe('n') do
          let(:value) { [super() - 1] }
          it('c') { LOG << value.to_s }
        end
      end
    RUBY
  end

  def test_method_missing_passes_keywords_on
    # Hash#inspect differs between Ruby versions.
    assert_equal [[[1], { a: 2 }], [[{ a: 2 }], {}]].map { |got| got.inspect.delete(' ') }, log(<<~RUBY)
      mod = Module.new { def method_missing(name, *args, **opts) = name == :dynamic ? [args, opts] : super }
      RSpec.configure { |c| c.include mod }
      RSpec.describe 'g' do
        it('a') { [dynamic(1, a: 2), dynamic({ a: 2 })].each { |got| LOG << got.inspect.delete(' ') } }
      end
    RUBY
  end

  # Metadata is built on demand, from the group's as it was when the example was defined.
  def test_group_metadata_changed_after_definition_does_not_reach_earlier_examples
    assert_equal %w[nil new], log(<<~RUBY)
      RSpec.describe 'g' do
        it('a') { |example| LOG << example.metadata[:added].inspect }
        metadata[:added] = 'new'
        it('b') { |example| LOG << example.metadata[:added] }
      end
    RUBY
  end

  def test_descriptions_that_look_like_a_method_are_joined_to_the_module
    spec = <<~RUBY
      descriptions = ['#a', '.b', '::C', 'd', "e\\n#f"].map do |text|
        RSpec.describe(String) { describe(text) }.children.first.metadata[:full_description]
      end
      warn descriptions.inspect
    RUBY

    assert_includes run_spec(spec).err, ['String#a', 'String.b', 'String::C', 'String d', "Stringe\n#f"].inspect
  end

  # Reports and `-e` go by these names.
  def test_groups_without_a_description_leave_their_space_as_with_rspec
    spec = <<~'RUBY'
      RSpec.describe do
        after { |example| warn "<#{example.full_description}>" }
        it('a') {}
        describe('b') { it('c') {} }
        describe { it('d') {} }
      end
    RUBY

    assert_equal "<a>\n< b c>\n<  d>\n", run_spec(spec).err
  end

  # So do the specs of rspec-retry, with a group in a sandbox.
  def test_a_group_that_ran_empty_runs_the_examples_it_gets_later
    assert_equal %w[late], log(<<~RUBY)
      group = RSpec.describe('g')
      group.run
      group.example('late') { LOG << 'late' }
    RUBY
  end

  def test_derived_metadata_and_generated_descriptions
    result = run_spec(<<~RUBY, '-fd')
      RSpec.configure { |c| c.define_derived_metadata(:slow) { |meta| meta[:skip] = 'too slow' } }
      RSpec.describe('g') { it('a', :slow) {}; it { expect(1).to eq 1 }; it('is not used') { expect(1).to eq 1 } }
    RUBY
    assert_includes result.out, 'a (PENDING: too slow)'
    assert_includes result.out, 'is expected to eq 1'
    assert_includes result.out, 'is not used'
  end

  DESCRIPTIONS_AFTERWARDS = <<~RUBY
    parent = Process.pid
    at_exit do
      next unless Process.pid == parent

      RSpec.world.all_examples.each do |example|
        warn [example.description, *example.metadata.values_at(:description, :full_description)].inspect
      end
    end
    RSpec.configure do |c|
      c.after { File.write('workers', "\#{[Process.pid, Thread.current] != [parent, Thread.main]}\n", mode: 'a') }
    end
    RSpec.describe('g') { it { expect(1).to eq 1 } }
    RSpec.describe('h') { it { expect(2).to eq 2 } }
  RUBY

  # Nobody asks for the metadata while the example runs, and a worker has to send it along.
  def test_a_generated_description_is_in_the_metadata_afterwards
    { '1' => false, '2' => true }.each do |workers, pooled|
      with_specs('a_spec.rb' => DESCRIPTIONS_AFTERWARDS) do |dir|
        result = rspec(dir, 'a_spec.rb', '--order', 'defined', env: { 'FAST_RSPEC_WORKERS' => workers })
        descriptions = { 'g' => 'is expected to eq 1', 'h' => 'is expected to eq 2' }

        assert_equal descriptions.map { |group, text| "#{[text, text, "#{group} #{text}"]}\n" }.join, result.err
        assert_equal "#{pooled}\n" * 2, File.read("#{dir}/workers")
      end
    end
  end

  # Upstream names a shared group once its examples have taken their copies of its metadata.
  def test_the_name_of_a_shared_group_is_not_metadata_of_its_examples
    result = run_spec(<<~RUBY)
      RSpec.configure { |c| c.before(:example, :shared_group_name) { raise 'not for these' } }
      RSpec.shared_examples('shared') do
        it 'a' do |example|
          names = [example.metadata, example.metadata[:example_group], self.class.metadata].map { |hash| hash[:shared_group_name] }
          expect(names).to eq [nil, nil, 'shared']
        end
      end
      RSpec.describe('g') { it_behaves_like 'shared' }
    RUBY

    assert_includes result.out, '1 example, 0 failures'
  end

  def test_it_is_metadata_of_examples_that_are_added_later
    result = run_spec(<<~RUBY)
      RSpec.configure { |c| c.before(:example, :shared_group_name) { |example| puts "hook for \#{example.description}" } }
      RSpec.shared_examples('shared') { it('inside') {} }
      RSpec.describe('g') do
        it_behaves_like('shared').it('added') { |example| puts example.metadata[:shared_group_name] }
      end
    RUBY

    assert_includes result.out, '2 examples, 0 failures'
    assert_equal ['hook for added', 'shared'], result.out.scan(/hook for \w+|^shared$/)
  end

  # Not from when somebody first asks: that may be an example that works in another directory.
  def test_paths_in_metadata_are_those_from_when_the_example_was_defined
    shared = <<~RUBY
      RSpec.shared_examples('shared') do
        it('moves') { |e| Dir.chdir('/') { expect(e.metadata[:absolute_file_path]).to eq "\#{HERE}/shared.rb" } }
      end
    RUBY
    spec = "HERE = Dir.pwd\nrequire './shared'\nRSpec.describe('g') { it_behaves_like 'shared' }"
    out = with_specs('shared.rb' => shared, 'a_spec.rb' => spec) { |dir| rspec(dir, 'a_spec.rb').out }

    assert_includes out, '1 example, 0 failures'
  end

  def test_an_instance_can_be_inspected_after_its_example
    assert_equal ['#<RSpec::ExampleGroups::G', '"a"', '(./a_spec.rb:4)>'], log(<<~RUBY)
      RSpec.configure { |c| c.after(:suite) { LOG << INSTANCES.first.inspect } }; INSTANCES = []
      RSpec.describe('g') { it('a') { INSTANCES << self } }
    RUBY
  end

  # What every example of every suite pays for.
  def test_an_example_without_hooks_costs_few_objects
    skip 'counts objects of CRuby' unless RUBY_ENGINE == 'ruby'
    result = run_spec(<<~RUBY)
      allocated = -> { GC.stat(:total_allocated_objects) }
      RSpec.configure do |c|
        c.before(:suite) { BEFORE = allocated.call }
        c.after(:suite) { warn (allocated.call - BEFORE) / 1000 }
        c.before(:example, :slow) { raise 'not for these' }
        c.include Module.new, :slow
      end
      RSpec.describe('g') { 1000.times { it('a') {} } }
    RUBY
    assert_equal 0, result.status
    assert_operator result.err.to_i, :<=, 10
  end

  # Asking for each number from 2 on, for each group, makes 45 questions of these 10 groups and some million
  # of a few thousand.
  def test_groups_of_one_name_are_numbered_without_counting_from_the_start
    names = log(<<~RUBY)
      ASKED = []
      RSpec::ExampleGroups.singleton_class.prepend(Module.new { def const_defined_on?(*) = (ASKED << 1) && super })
      module RSpec::ExampleGroups; G_3 = 1; end
      groups = Array.new(10) { RSpec.describe('g') { it {} } }
      nested = RSpec.describe('n') { 2.times { describe('g') { it {} } } }
      LOG.concat((groups + nested.children).map { |group| group.name.delete_prefix('RSpec::ExampleGroups::') })
      LOG << ASKED.size
    RUBY

    assert_equal %w[G G_2 G_4 G_5 G_6 G_7 G_8 G_9 G_10 G_11 N::G N::G_2], names[0..-2]
    assert_operator names.last.to_i, :<, 30
  end

  private

  def log(spec)
    result = run_spec("LOG = []\nat_exit { warn LOG.join(' ') }\n#{spec}")

    assert_equal 0, result.status
    result.err.split
  end
end
