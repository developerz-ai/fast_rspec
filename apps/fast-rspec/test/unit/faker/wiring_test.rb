# frozen_string_literal: true

require 'fast_rspec/batteries/faker'

class FakerWiringTest < Minitest::Test
  WIRING = FastRspec::Batteries::Faker::Wiring
  HOOKS = FastRspec::Runner::Hooks

  def test_workers_repeat_their_own_values_and_differ_from_each_other
    installed do
      first, again, other = [0, 0, 1].map { |id| on_worker(id) }

      assert_equal first, again
      assert_equal 2, [first, other].uniq.size
    end
  end

  def test_srand_in_a_test_still_decides_the_values
    installed do
      HOOKS.run(:worker_boot, 3)
      srand(42)
      after_boot = Faker::Name.name
      srand(42)

      assert_equal Faker::Name.name, after_boot
    end
  end

  def test_a_generator_the_user_set_is_kept
    random = Faker::Config.random = Random.new(5)

    assert_predicate WIRING, :configured_by_user?
    installed do
      HOOKS.run(:worker_boot, 1)

      assert_operator Faker::Config.random, :equal?, random
    end
  ensure
    Faker::Config.random = nil
  end

  # What a command that repeats a worker thread's units does, in the main thread.
  def test_every_unit_is_seeded_again
    values = [1, 2, 1].map do |seed|
      WIRING.seed_thread(seed)
      draws_of(Faker::Config.random)
    end

    assert_equal([1, 2, 1].map { |seed| draws_of(Random.new(seed)) }, values)
    refute_predicate WIRING, :configured_by_user?
  ensure
    Faker::Config.random = nil
  end

  def test_worker_threads_get_copies_of_the_generator_the_user_set_as_it_stands
    random = Faker::Config.random = Random.new(5)
    random.rand
    expected = draws_of(random.dup) if copies_state?
    installed do
      draws = Array.new(2) do
        Thread.new do
          HOOKS.run(:worker_boot, 1)
          draws_of(Faker::Config.random)
        end.value
      end

      assert_equal draws[0], draws[1]
      refute_equal draws[0], draws_of(Random.new(5))
      assert_equal expected, draws[0] if expected
    end
  ensure
    Faker::Config.random = nil
  end

  def test_worker_threads_get_a_generator_of_their_own_and_the_main_locale
    Faker::Config.locale = :de
    installed do
      Faker::Config.locale = nil
      settings = Thread.new do
        HOOKS.run(:worker_boot, 1)
        [Faker::Config.locale, Faker::Config.random.seed]
      end.value

      assert_equal [:de, 1235], settings
    end
  ensure
    Faker::Config.locale = Faker::Config.default_locale = nil
  end

  private

  def installed
    2.times { WIRING.install!(seed: 1234) }
    HOOKS.run(:before_fork, 2, 1.0) # as a pool does: other hooks may be there as well
    yield
  ensure
    %i[before_fork worker_boot].each { |event| HOOKS.off(event, :faker) }
    srand
  end

  def draws_of(random) = Array.new(3) { random.rand(1000) }

  # TruffleRuby's Random#dup shares the original's state.
  def copies_state?
    original = Random.new(1)
    original.dup.rand
    original.rand == Random.new(1).rand
  end

  def on_worker(id)
    HOOKS.run(:worker_boot, id)
    Array.new(5) { Faker::Name.name }
  end
end
