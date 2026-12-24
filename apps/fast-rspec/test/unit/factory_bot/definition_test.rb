# frozen_string_literal: true

require_relative 'support'

module FactoryBotTests
  class DefinitionTest < Case
    def test_overrides_win_and_replaced_blocks_never_run
      define { factory(:user, class: User) { name { raise 'evaluated' } } }

      assert_equal 'Ann', FactoryBot.build(:user, name: 'Ann').name
      assert_equal 'Bob', FactoryBot.build(:user, 'name' => 'Bob').name
    end

    def test_attributes_are_computed_once_per_instance
      calls = 0
      define do
        factory :user, class: User do
          name { (calls += 1).to_s }
          email { "#{name}@#{name}" }
        end
      end

      assert_equal '1@1', FactoryBot.build(:user).email
      assert_equal '2@2', FactoryBot.build(:user).email
    end

    def test_attribute_blocks_of_every_calling_convention
      define do
        factory :user, class: User do
          name { 'plain' }
          email { |evaluator| "#{evaluator.name}@x" }
          add_attribute(:role, &-> { "lambda #{name}" })
          add_attribute(:id, &:name)
        end
      end

      assert_equal ['plain', 'plain@x', 'lambda plain', 'plain'], FactoryBot.build(:user).to_a.first(4)
    end

    def test_nested_traits_reach_siblings_and_transients
      define do
        factory :user, class: User do
          transient { prefix { 'Dr' } }
          name { "#{prefix} Ann" }
          trait(:admin) { role { 'admin' } }
          trait(:boss) do
            admin
            prefix { 'Sir' }
          end
        end
      end
      boss = FactoryBot.build(:user, :boss)

      assert_equal ['Sir Ann', 'admin'], [boss.name, boss.role]
      assert_equal 'Mx Ann', FactoryBot.build(:user, :admin, prefix: 'Mx').name
    end

    # Upstream binds a global trait to the first factory that uses it.
    def test_a_global_trait_uses_the_traits_of_each_factory
      define do
        trait(:titled) { title_part }
        factory(:doctor, class: User) { trait(:title_part) { name { 'Dr' } } }
        factory(:knight, class: User) { trait(:title_part) { name { 'Sir' } } }
      end

      names = %i[doctor knight].map { |factory| FactoryBot.build(factory, :titled).name }

      assert_equal %w[Dr Sir], names
    end

    def test_foreign_key_override_replaces_the_association
      define do
        factory(:user, class: User)
        factory(:post, class: Post) { association :author, factory: :user }
      end
      post = FactoryBot.build(:post, author_id: 7)

      assert_equal [nil, 7], [post.author, post.author_id]
      assert_equal [User], [FactoryBot.build(:post).author.class]
    end

    def test_modify_reaches_compiled_factories_traits_and_children
      define do
        factory :user, class: User do
          name { 'old' }
          trait(:admin) { role { 'admin' } }
          factory :child
        end
      end
      builds = -> { [FactoryBot.build(:user), FactoryBot.build(:user, :admin), FactoryBot.build(:child)].map(&:name) }

      assert_equal %w[old old old], builds.call
      FactoryBot.modify { factory(:user) { name { 'new' } } }

      assert_equal %w[new new new], builds.call
    end

    # An application may modify all the factories of an engine. Forgetting all for each of them is a square.
    def test_modify_forgets_what_is_compiled_once_however_many_factories_it_changes
      define { 5.times { |number| factory(:"user_#{number}", class: User) { name { 'old' } } } }
      forgotten = []
      FactoryBot.factories.each do |factory|
        factory.define_singleton_method(:recompile) { (forgotten << name) && super() }
      end
      FactoryBot.modify { 5.times { |number| factory(:"user_#{number}") { name { 'new' } } } }

      assert_equal 5, forgotten.size
      assert_equal %w[new], Array.new(5) { |number| FactoryBot.build(:"user_#{number}").name }.uniq
    end

    def test_what_a_failing_modify_has_changed_counts
      define { factory(:user, class: User) { name { 'old' } } }
      FactoryBot.build(:user)
      raised(KeyError) { FactoryBot.modify { factory(:user) { name { 'new' } } && factory(:unknown) } }

      assert_equal 'new', FactoryBot.build(:user).name
    end

    def test_attributes_named_after_kernel_methods_or_later_core_extensions
      Object.class_eval { def fast_rspec_late_extension = raise('shadowed') }
      attributes = Struct.new(:format, :fast_rspec_late_extension)
      define do
        factory :odd, class: attributes do
          format { 'a4' }
          fast_rspec_late_extension { 'fine' }
        end
      end

      assert_equal %w[a4 fine], FactoryBot.build(:odd).to_a
    ensure
      Object.send(:remove_method, :fast_rspec_late_extension)
    end

    def test_an_attribute_may_take_the_name_of_another_ones_compiled_method
      define do
        factory :user, class: Struct.new(:name, :__compute_name) do
          name { 'Alice' }
          __compute_name { 'other' }
        end
      end

      assert_equal %w[Alice other], FactoryBot.build(:user).to_a
    end

    def test_a_model_that_is_an_array_is_built_whole
      model = Class.new(Array) { attr_accessor :name }
      define { factory(:list, class: model) { name { 'list' } } }

      list = FactoryBot.build(:list)

      assert_equal [model, 'list', []], [list.class, list.name, list.to_a]
    end

    class Task
      attr_accessor :status

      def self.defined_enums = { 'status' => statuses }
      def self.statuses = { 'queued' => 0, 'done' => 1 }
    end

    def test_a_factory_decides_for_its_children_whether_enums_make_traits
      define do
        factory :task, class: Task, automatically_define_enum_traits: false do
          factory(:late_task)
          factory(:plain_task, automatically_define_enum_traits: true)
        end
      end

      assert_equal 1, FactoryBot.build(:plain_task, :done).status
      assert_equal 'Trait not registered: "done". No registered traits. Referenced within "late_task" definition',
                   raised(KeyError) { FactoryBot.build(:late_task, :done) }.message
      assert_equal 'automatically_define_enum_traits must be true or false',
                   raised(ArgumentError) { define { factory(:task, automatically_define_enum_traits: 'no') } }.message
    end

    # The option is about traits of its own. It inherits all that its parent has, from enums or not, as with
    # factory_bot 6.7.0.
    def test_a_child_without_traits_for_enums_has_those_of_its_parent
      define do
        factory(:task, class: Task) { factory(:child_task, automatically_define_enum_traits: false) }
        factory(:other_task, parent: :task, automatically_define_enum_traits: false)
        factory(:plain_task, class: Task, automatically_define_enum_traits: false)
      end

      assert_equal([1, 1], %i[child_task other_task].map { |name| FactoryBot.build(name, :done).status })
      assert_match(/\ATrait not registered: "done"/, raised(KeyError) { FactoryBot.build(:plain_task, :done) }.message)
    end

    # Beside a real trait it is an error, upstream too.
    def test_nil_in_place_of_the_only_trait_means_none
      define { factory(:user, class: User) { trait(:admin) { role { 'admin' } } } }

      assert_equal [nil, nil], [FactoryBot.build(:user, nil), FactoryBot.build(:user, nil, false)].map(&:role)
      assert_match(/\ATrait not registered: nil/, raised(KeyError) { FactoryBot.build(:user, nil, :admin) }.message)
    end

    def test_an_unknown_trait_is_answered_with_the_known_ones
      define do
        trait(:shared)
        factory(:user, class: User) { trait(:admin) }
      end
      error = raised(KeyError) { FactoryBot.build(:user, :admim) }

      assert_equal 'Trait not registered: "admim". Registered traits: [:admin, :shared]. ' \
                   'Referenced within "user" definition', error.message
      assert_includes error.detailed_message, 'Did you mean?'
    end

    def test_enum_traits_without_active_support
      define { factory(:user, class: User) { traits_for_enum :role, %w[admin guest] } }

      assert_equal 'guest', FactoryBot.build(:user, :guest).role
    end

    def test_upstream_messages
      define do
        factory(:user, class: User) { missing_trait }
        factory(:post, class: 'NoSuchThing')
      end

      assert_equal 'Trait not registered: "missing_trait". No registered traits. Referenced within "user" definition',
                   raised(KeyError) { FactoryBot.build(:user) }.message
      assert_includes raised(NameError) { FactoryBot.build(:post) }.message, 'NoSuchThing'
      assert_equal 'Factory already registered: user',
                   raised(FactoryBot::DuplicateDefinitionError) { FactoryBot.define { factory :user } }.message
    end
  end
end
