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

  def test_derived_metadata_and_generated_descriptions
    result = run_spec(<<~RUBY, '-fd')
      RSpec.configure { |c| c.define_derived_metadata(:slow) { |meta| meta[:skip] = 'too slow' } }
      RSpec.describe('g') { it('a', :slow) {}; it { expect(1).to eq 1 }; it('is not used') { expect(1).to eq 1 } }
    RUBY
    assert_includes result.out, 'a (PENDING: too slow)'
    assert_includes result.out, 'is expected to eq 1'
    assert_includes result.out, 'is not used'
  end

  private

  def log(spec)
    result = run_spec("LOG = []\nat_exit { warn LOG.join(' ') }\n#{spec}")

    assert_equal 0, result.status
    result.err.split
  end
end
