# frozen_string_literal: true

require_relative 'support'

module FactoryBotTests
  class SequenceTest < Case
    def test_uris_set_and_rewind
      define do
        sequence(:email) { |n| "global#{n}" }
        factory :user, class: User, aliases: [:author] do
          sequence(:email) { |n| "user#{n}" }
        end
      end

      assert_equal %w[global1 user1], [FactoryBot.generate(:email), FactoryBot.generate(:user, :email)]
      FactoryBot.set_sequence(:author, :email, 50)

      assert_equal %w[user50 user51], [FactoryBot.build(:user).email, FactoryBot.generate('user/email')]
      FactoryBot.rewind_sequence(:user, :email)

      assert_equal %w[global2 user1], [FactoryBot.generate(:email), FactoryBot.build(:user).email]
    end

    def test_a_value_that_cannot_be_reached_leaves_the_sequence_alone
      define { sequence(:letter, %w[a b c].to_enum) }
      FactoryBot.generate(:letter)

      assert_equal "Unable to find 'z' in the sequence.",
                   raised(ArgumentError) { FactoryBot.set_sequence(:letter, 'z') }.message
      assert_equal 'b', FactoryBot.generate(:letter)
    end

    def test_seeking_gives_up_after_the_timeout_and_restores_the_position
      define { sequence(:code, 'a') }
      FactoryBot.generate(:code)
      FactoryBot.sequence_setting_timeout = 0.05

      raised(ArgumentError) { FactoryBot.set_sequence(:code, 'zzzzzzzz') }
      Process.stub(:clock_gettime, 0) { raised(ArgumentError) { FactoryBot.set_sequence(:code, 'zzzzzzzz') } }

      assert_equal 'b', FactoryBot.generate(:code)
    ensure
      FactoryBot.sequence_setting_timeout = 3
    end

    def test_threads_never_share_a_value
      define do
        factory :user, class: User do
          sequence(:email) { |n| n }
          trait(:admin) { role { 'admin' } }
        end
      end
      users = in_threads { FactoryBot.build_stubbed(:user, :admin) }

      assert_equal (1..4000).to_a, users.map(&:email).sort
      assert_equal 4000, users.uniq(&:id).size
      assert_equal ['admin'], users.map(&:role).uniq
    end

    def test_threads_take_turns_with_an_enumerator
      define { sequence(:letter, ('a'..).each) }
      letters = Array.new(3) { Thread.new { Array.new(2) { FactoryBot.generate(:letter) } }.value }

      assert_equal [%w[a b], %w[c d], %w[e f]], letters
      FactoryBot.set_sequence(:letter, 'b')

      assert_equal 'b', Thread.new { FactoryBot.generate(:letter) }.value
    end

    def test_a_fresh_enumerator_runs_only_for_the_values_drawn
      yielded = []
      letters = Enumerator.new do |yielder|
        %w[a b].each do |letter|
          yielded << letter
          yielder << letter
        end
      end
      define { sequence(:letter, letters) }

      assert_equal(%w[a b], Array.new(2) { FactoryBot.generate(:letter) })
      assert_equal %w[a b], yielded
    end

    def test_an_enumerator_that_refuses_to_be_copied_is_drawn_from
      uncopyable = Class.new(Enumerator) { def initialize_copy(_other) = raise('no copies') }
      define { sequence(:letter, uncopyable.new { |yielder| %w[a b].each { |letter| yielder << letter } }) }

      assert_equal(%w[a b], Array.new(2) { FactoryBot.generate(:letter) })
    end

    def test_an_enumerator_advanced_beforehand_never_repeats_a_value
      letters = %w[a b c].each
      letters.next
      define { sequence(:letter, letters) }

      assert_equal 'b', FactoryBot.generate(:letter)
      # Its position is unknown, so another thread fails as upstream's would, instead of a repeat.
      Thread.new { raised(ArgumentError) { FactoryBot.generate(:letter) } }.join

      assert_equal 'c', FactoryBot.generate(:letter)
    end

    def test_a_sequence_added_while_indexing_is_found
      sequences = FactoryBot::InlineSequences.new
      late = FactoryBot::Sequence.new(:late)
      early = FactoryBot::Sequence.new(:early)
      early.uri_manager.define_singleton_method(:uri_list) do
        sequences << late
        super()
      end
      sequences << early

      assert_equal([early, late], %i[early late].map { |uri| sequences.at(uri) })
    end

    private

    def in_threads(&block) = Array.new(8) { Thread.new { Array.new(500, &block) } }.flat_map(&:value)
  end
end
