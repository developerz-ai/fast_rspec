# frozen_string_literal: true

require_relative 'support'

module FactoryBotTests
  class StrategyTest < Case
    def test_callbacks_run_in_order_and_once_per_instance
      log = []
      define do
        after(:build) { log << :global }
        trait(:logged) { after(:build) { log << :trait } }
        factory :user, class: User, traits: %i[logged logged] do
          before(:create) { |user| log << user.saved }
          after(:create) { |user, evaluator| log << user.saved << evaluator.name }
          name { 'Ann' }
        end
      end
      FactoryBot.create(:user)

      assert_equal [:global, :trait, nil, true, 'Ann'], log
    end

    def test_attributes_for_leaves_associations_and_transients_out
      define do
        factory(:user, class: User)
        factory :post, class: Post do
          transient { shout { true } }
          title { shout ? 'HI' : 'hi' }
          association :author, factory: :user
        end
      end

      assert_equal({ title: 'HI' }, FactoryBot.attributes_for(:post))
    end

    def test_build_stubbed_looks_persisted_and_refuses_to_save
      define { factory(:user, class: User) }
      FactoryBot.build_stubbed_starting_id = 5
      first, second = FactoryBot.build_stubbed_pair(:user)

      assert_equal [5, 6], [first.id, second.id]
      assert_equal [true, Time], [first.persisted?, first.created_at.class]
      assert_equal "stubbed models are not allowed to access the database - #{User}#save!()",
                   raised(RuntimeError) { first.save! }.message
    ensure
      FactoryBot.build_stubbed_starting_id = 1001
    end

    def test_constructor_attributes_are_not_assigned_again
      person = Class.new do
        attr_reader :name

        def initialize(name) = @name = name
      end
      define do
        factory :person, class: person do
          name { 'Ann' }
          initialize_with { new(name) }
        end
      end

      assert_equal 'Ann', FactoryBot.build(:person).name
    end

    def test_to_create_with_evaluator_and_skip_create
      define do
        factory :user, class: User do
          transient { via { :custom } }
          to_create { |user, evaluator| user.saved = evaluator.via }
          factory(:unsaved) { skip_create }
        end
      end

      assert_equal [:custom, nil], [FactoryBot.create(:user).saved, FactoryBot.create(:unsaved).saved]
    end

    def test_custom_strategy_gets_list_and_pair
      strategy = Class.new do
        def association(runner) = runner.run
        def result(evaluation) = evaluation.hash.keys
        def to_sym = :keys
      end
      define { factory(:user, class: User) { name { 'Ann' } } }
      FactoryBot.register_strategy(:keys_of, strategy)

      assert_equal [%i[name], %i[name role]], [FactoryBot.keys_of(:user), FactoryBot.keys_of(:user, role: 1)]
      assert_equal 3, FactoryBot.keys_of_list(:user, 3).size
      assert_equal 2, FactoryBot.keys_of_pair(:user).size
    end

    def test_lint_names_the_broken_factory_and_trait
      define do
        factory :user, class: User do
          name { 'Ann' }
          trait(:broken) { name { raise 'boom' } }
        end
      end
      FactoryBot.lint

      error = raised(FactoryBot::InvalidFactoryError) { FactoryBot.lint(traits: true) }

      assert_equal "The following factories are invalid:\n\n* user+broken - boom (RuntimeError)", error.message
    end
  end
end
