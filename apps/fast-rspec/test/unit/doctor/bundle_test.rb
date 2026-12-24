# frozen_string_literal: true

require 'test_helper'
require 'bundler'
require 'fast_rspec/doctor'

# The bundle that `--fix` goes by after it has changed the Gemfile, before anybody has installed it.
class DoctorBundleTest < Minitest::Test
  # In this order minitest comes ahead of ours once nothing earlier in the alphabet needs it.
  NEEDS = { 'activesupport' => %w[minitest i18n], 'i18n' => %w[concurrent-ruby], 'concurrent-ruby' => [],
            'factory_bot' => %w[activesupport], 'minitest' => %w[prism], 'prism' => [], 'Ascii85' => [],
            'minitest-reporters' => %w[minitest ansi], 'ansi' => [], 'fast_rspec' => [] }.freeze

  def test_the_gems_are_in_the_order_that_bundler_will_give_them
    [%w[factory_bot minitest-reporters Ascii85], %w[minitest-reporters Ascii85], %w[factory_bot]].each do |named|
      bundle = after(named)

      assert_equal order_of_bundler(bundle.needs.keys), bundle.load_path.map(&:first).uniq.reverse, named
    end
    assert_empty ahead_of_ours(after(%w[factory_bot]))
    assert_equal %w[prism], ahead_of_ours(after(%w[minitest-reporters]))
  end

  def test_what_a_gem_brought_along_goes_with_it
    bundle = after(%w[minitest-reporters])

    assert_equal %w[ansi fast_rspec minitest minitest-reporters prism], bundle.needs.keys.sort
    assert_equal bundle.needs.keys.sort, bundle.versions.keys.sort
  end

  private

  def after(named)
    all = FastRspec::Doctor::Bundle.new(
      named: NEEDS.keys, unrequired: [], elsewhere: {}, versions: NEEDS.transform_values { Gem::Version.new('1') },
      needs: NEEDS.except('fast_rspec'), load_path: NEEDS.keys.map { |gem| [gem, "/#{gem}/lib"] }
    )
    all.with([*named, 'fast_rspec'].to_h { |gem| [gem, [:test]] }, unrequired: [])
  end

  def ahead_of_ours(bundle) = bundle.load_path.map(&:first).take_while { |gem| gem != 'fast_rspec' } & %w[prism]

  def order_of_bundler(names)
    specs = names.map do |name|
      Gem::Specification.new(name, '1') { |spec| NEEDS[name].each { |other| spec.add_dependency(other) } }
    end
    Bundler::SpecSet.new(specs).to_a.map(&:name)
  end
end
