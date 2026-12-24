# frozen_string_literal: true

require_relative 'support'

module FactoryBotTests
  # In processes of their own: the wiring changes test frameworks globally.
  class WiringTest < Case
    parallelize_me! # every test is a process of its own

    WIRING = 'FastRspec::Batteries::FactoryBot::Wiring'
    PREAMBLE = "require 'fast_rspec'; require 'fast_rspec/batteries/factory_bot/wiring'; W = #{WIRING};".freeze

    def test_applies_by_looking_only
      in_project do |dir|
        script = "#{PREAMBLE} p [W.applies?, W.configured_by_user?, defined?(FactoryBot)]"

        assert_equal '[true, false, nil]', ruby(script, chdir: dir)
      end
      Dir.mktmpdir { |dir| assert_equal 'false', ruby("#{PREAMBLE} p W.applies?", chdir: dir) }
    end

    def test_the_methods_are_there_and_the_suites_own_win
      in_project do |dir|
        File.write("#{dir}/spec/own_spec.rb", <<~RUBY)
          RSpec.describe 'factories' do
            let(:create) { :mine }
            it('works') { expect([build(:thing).class, create]).to eq [Object, :mine] }
          end
        RUBY
        File.write("#{dir}/own_test.rb", <<~RUBY)
          require 'minitest/autorun'
          module Mine; def create = :mine; end
          class Minitest::Test; include Mine; end
          class OwnTest < Minitest::Test
            def test_works = assert_equal([Object, :mine], [build(:thing).class, create])
          end
        RUBY

        assert_includes command('rspec', chdir: dir), '1 example, 0 failures'
        assert_includes command('minitest', 'own_test.rb', chdir: dir), '1 runs, 1 assertions, 0 failures, 0 errors'
      end
    end

    # As in a suite that calls FactoryBot by its name, and has shortcuts of its own.
    def test_methods_at_the_top_level_win_but_not_over_an_include
      in_project do |dir|
        File.write("#{dir}/spec/own_spec.rb", <<~RUBY)
          def create(*) = :mine
          def build(name) = [:mine, FactoryBot.build(name).class]
          RSpec.configure { |config| config.include FactoryBot::Syntax::Methods, :asked }
          RSpec.describe('factories') do
            it('are its own') { expect([create(:thing), build(:thing)]).to eq [:mine, [:mine, Object]] }
            it('are ours', :asked) { expect(build(:thing).class).to eq Object }
          end
        RUBY

        assert_includes command('rspec', chdir: dir), '2 examples, 0 failures'
      end
    end

    def test_the_methods_of_a_strategy_that_the_suite_registers_are_there
      in_project do |dir|
        File.write("#{dir}/spec/own_spec.rb", <<~RUBY)
          class Named < FactoryBot::Strategy::Build; def result(_) = :named; end
          FactoryBot.register_strategy(:named, Named)
          RSpec.describe('strategy') { it('works') { expect([named(:thing), *named_pair(:thing)]).to eq [:named] * 3 } }
        RUBY

        assert_includes command('rspec', chdir: dir), '1 example, 0 failures'
      end
    end

    # Threads load the definitions before their first test.
    def test_factories_of_another_kind_are_not_ours_to_load
      in_project do |dir|
        File.write("#{dir}/spec/factories.rb", "OWN = defined?(OWN) ? raise('loaded twice') : 1\n")
        2.times do |index|
          File.write("#{dir}/spec/own#{index}_spec.rb", <<~RUBY)
            require_relative 'factories'
            RSpec.describe('own') { it('works') { expect(OWN).to eq 1 } }
          RUBY
        end
        env = { 'FAST_RSPEC_POOL' => 'thread', 'FAST_RSPEC_WORKERS' => '2' }

        assert_includes command('rspec', chdir: dir, env: env), '2 examples, 0 failures'
      end
    end

    def test_install_twice_registers_definitions_once
      in_project do |dir|
        script = "#{PREAMBLE} 2.times { W.install! }; FactoryBot.build(:thing); p FactoryBot.factories.map(&:name)"

        assert_equal '[:thing, :broken]', ruby(script, chdir: dir)
      end
    end

    def test_user_definitions_are_left_alone
      in_project do |dir|
        script = "#{PREAMBLE} require 'factory_bot'; FactoryBot.define { factory(:mine) }; W.install!; " \
                 'p W.configured_by_user?, FactoryBot.factories.map(&:name)'

        assert_equal "true\n[:mine]", ruby(script, chdir: dir)
      end
    end

    # Loading twice raises, and a suite may do it as late as in a `before(:suite)` hook.
    def test_a_suite_may_still_load_its_definitions_after_install
      in_project do |dir|
        script = "#{PREAMBLE} W.install!; FactoryBot.find_definitions; p FactoryBot.build(:thing).class, " \
                 'FactoryBot.factories.count'

        assert_equal "Object\n2", ruby(script, chdir: dir)
      end
    end

    def test_definitions_load_when_first_needed_and_unknown_names_still_raise
      in_project do |dir|
        script = "#{PREAMBLE} W.install!; p FactoryBot.factories.count, FactoryBot.generate(:number), " \
                 'FactoryBot.build(:thing).class, (FactoryBot.build(:nope) rescue $!.message)'

        assert_equal "0\n1\nObject\n\"Factory not registered: \\\"nope\\\"\"", ruby(script, chdir: dir)
      end
    end

    # The classes whose factories the hook compiles.
    COMPILED = <<~RUBY
      compiled = []
      FactoryBot::CompiledFactory.singleton_class.prepend(Module.new { define_method(:new) { |*a| compiled << a[1]; super(*a) } })
      FastRspec::Runner::Hooks.run(:before_fork, 2, 60)
    RUBY

    def test_factories_are_compiled_before_the_fork_and_broken_ones_wait_for_their_test
      in_project do |dir|
        script = <<~RUBY
          #{PREAMBLE}
          W.install!
          FactoryBot.find_definitions
          #{COMPILED}
          FactoryBot.build(:thing)
          p compiled, (FactoryBot.build(:broken) rescue $!.class)
        RUBY

        assert_equal "[Object]\nNameError", ruby(script, chdir: dir)
      end
    end

    def test_compiling_before_the_fork_ends_when_its_time_is_up
      in_project do |dir|
        script = <<~RUBY
          #{PREAMBLE}
          W.install!
          FactoryBot.define { 20.times { |number| factory(:"number_\#{number}", class: Object) } }
          compiled = 0
          FactoryBot::CompiledFactory.singleton_class.prepend(Module.new { define_method(:new) { |*a| compiled += 1; sleep 0.02; super(*a) } })
          FastRspec::Runner::Hooks.run(:before_fork, 2, 0.05)
          p compiled < 10, FactoryBot.build(:number_19).class
        RUBY

        assert_equal "true\nObject", ruby(script, chdir: dir)
      end
    end

    # What the suite has not loaded would be the greater part of an app, for a run of a few files.
    def test_compiling_before_the_fork_loads_no_class
      in_project do |dir|
        FileUtils.mkdir_p("#{dir}/lib/shop")
        File.write("#{dir}/lib/user.rb", 'class User; end')
        File.write("#{dir}/lib/shop/item.rb", 'class Shop::Item; end')
        script = <<~RUBY
          #{PREAMBLE}
          autoload :User, '#{dir}/lib/user'
          module Shop; autoload(:Item, '#{dir}/lib/shop/item'); class Order; end; end
          W.install!
          FactoryBot.define do
            factory(:user) { factory(:admin) }
            factory(:item, class: 'Shop::Item')
            factory(:order, class: 'shop/order')
            factory(:row, class: Struct.new(:id))
          end
          #{COMPILED}
          p compiled.size, compiled.first, Object.autoload?(:User).nil?, Shop.autoload?(:Item).nil?
          p [FactoryBot.build(:admin), FactoryBot.build(:item)].map(&:class)
        RUBY

        assert_equal "2\nShop::Order\nfalse\nfalse\n[User, Shop::Item]", ruby(script, chdir: dir)
      end
    end

    private

    def command(name, *, chdir:, env: {})
      paths = %w[lib/compat lib].map { |dir| "-I#{File.join(ROOT, dir)}" }
      Open3.capture2e(env, RbConfig.ruby, *paths, File.join(ROOT, 'exe', name), *, chdir: chdir).first
    end

    def in_project
      Dir.mktmpdir do |dir|
        Dir.mkdir(File.join(dir, 'spec'))
        File.write(File.join(dir, 'spec/factories.rb'),
                   'FactoryBot.define { sequence(:number); factory(:thing, class: Object); factory(:broken) }')
        yield dir
      end
    end
  end
end
